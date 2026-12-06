// Developed by Aadhar Agarwal
// Bridge that reads and changes the configuration through the RCA Product Configurator Business APIs.

import getAddableProductRefs from "@salesforce/apex/ProductConfigProvider.getAddableProductRefs";
import getComponentOptionCodes from "@salesforce/apex/ProductConfigProvider.getComponentOptionCodes";
import {
  callConfiguratorAction,
  callConfigure,
  buildConfigureReadPayload,
  buildLoadInstancePayload,
  buildGetInstancePayload,
  buildSaveInstancePayload,
  buildAddLinePayload,
  buildDeleteNodePayload,
  newNodeRef,
  extractContextId,
  extractLines,
  extractTotalAmount,
  extractViolations,
  extractCatalogComponents,
  extractRootProductId,
  extractComponentLines,
  extractAttributeValues,
  extractAttributeDefaults,
  extractProductName,
  findRootLineId,
  hasTransactionData
} from "./configuratorBridge";

// The live implementation of the getState/applySelection/onExternalChange interface, built on the stateful Business API family.

// Correlates a raw line back to an option code.
function toOptionCode(line, optionCodeByProductId) {
  const byProductId = line?.Product ? optionCodeByProductId.get(line.Product) : null;
  return byProductId ?? line?.ProductCode ?? null;
}

export function createRcaBridge({ transactionId, transactionLineId, optionCodes, frameOptionCode, accountId, sharedContextId, getSharedContextId }) {
  if (!transactionId) {
    throw new Error("createRcaBridge requires transactionId.");
  }

  // When the native Data Manager's own context id is available, the bridge joins that session instead of opening its own.
  function currentSharedContextId() {
    if (typeof getSharedContextId === "function") {
      return getSharedContextId() || null;
    }
    return sharedContextId || null;
  }

  let lastState = { lines: [], violations: [], totalAmount: null };
  const refsCache = new Map();
  const optionCodeByProductId = new Map();
  let refsPrefetch;
  let externalChangeCallback;

  // Bundle structure, refreshed from every catalog-bearing read.
  let catalogRefs = {};
  let rootProductId = null;
  let resolvedParentLineId = null;
  let catalogRead = false;

  // ProductRelatedComponent Id to option code, read from the product structure rather than a configure response.
  let componentCodesFromProduct = {};
  let componentCodesPrefetch;

  // Do not resolve rootProductId from metadata as a fallback when the catalog is absent.
  async function prefetchComponentCodes() {
    if (!frameOptionCode) {
      return undefined;
    }
    if (!componentCodesPrefetch) {
      componentCodesPrefetch = getComponentOptionCodes({ frameOptionCode })
        .then((result) => {
          componentCodesFromProduct = result ?? {};
        })
        .catch(() => {
          // Non-fatal: the catalog path can still supply the mapping when it is available.
          componentCodesFromProduct = {};
        });
    }
    return componentCodesPrefetch;
  }

  // The parent bundle line's real QuoteLineItem Id, which the QuoteLineRelationship must point at.
  function parentLineId(response) {
    if (typeof transactionLineId === "string" && transactionLineId.startsWith("0QL")) {
      return transactionLineId;
    }
    if (rootProductId && hasTransactionData(response)) {
      const root = extractLines(response).find((line) => line.Product === rootProductId && typeof line.id === "string");
      if (root?.id?.startsWith("0QL")) {
        return root.id;
      }
    }
    return resolvedParentLineId;
  }

  // Absorbs the bundle structure from a catalog-bearing response, guarded so a response without catalog data never clears what is already known.
  function absorbCatalog(response) {
    const components = extractCatalogComponents(response);
    if (Object.keys(components).length) {
      catalogRefs = components;
      Object.keys(components).forEach((code) => {
        if (components[code].productId) {
          optionCodeByProductId.set(components[code].productId, code);
        }
      });
    }
    rootProductId = extractRootProductId(response) ?? rootProductId;
    resolvedParentLineId = parentLineId(response) ?? resolvedParentLineId;
    catalogRead = true;
  }

  function normalizeState(response) {
    // A hard failure comes back with no transaction data at all.
    const rootLineId = findRootLineId(response, transactionLineId, rootProductId);
    const lines = hasTransactionData(response)
      ? extractComponentLines(response, rootLineId).map((line, index) => ({
          id: line.id ?? `line-${index}`,
          optionCode: toOptionCode(line, optionCodeByProductId),
          quantity: line.Quantity ?? null,
          subtotal: line.Subtotal ?? null
        }))
      : lastState.lines;
    const totalAmount = hasTransactionData(response) ? extractTotalAmount(response) : lastState.totalAmount;

    // Carried on the state so the viewer can resolve an isSelected message.
    const optionCodeByRelatedComponentId = { ...componentCodesFromProduct };
    Object.keys(catalogRefs).forEach((code) => {
      const relatedComponentId = catalogRefs[code]?.productRelatedComponentId;
      if (relatedComponentId) {
        optionCodeByRelatedComponentId[relatedComponentId] = code;
      }
    });

    // Option code to Product2 Id.
    const productIdByOptionCode = {};
    Object.keys(catalogRefs).forEach((code) => {
      if (catalogRefs[code]?.productId) {
        productIdByOptionCode[code] = catalogRefs[code].productId;
      }
    });
    optionCodeByProductId.forEach((code, productId) => {
      productIdByOptionCode[code] = productIdByOptionCode[code] ?? productId;
    });

    // RootLineId scopes which COMPONENTS are on the configuration.
    const attributeDefaults = extractAttributeDefaults(response, rootLineId);

    lastState = {
      lines,
      violations: extractViolations(response),
      totalAmount,
      optionCodeByRelatedComponentId,
      productIdByOptionCode,
      // The bundle line itself.
      rootLineId: hasTransactionData(response) ? rootLineId : (lastState.rootLineId ?? null),
      // Saved attribute values, so reopening a configuration renders the way it was left.
      attributeValues: hasTransactionData(response) ? extractAttributeValues(response, rootLineId) : (lastState.attributeValues ?? {}),
      // Like productName, only a catalog-bearing read carries these.
      attributeDefaults: Object.keys(attributeDefaults).length ? attributeDefaults : (lastState.attributeDefaults ?? {}),
      // Only a catalog-bearing read carries it, so never let a later read blank it out.
      productName: extractProductName(response) ?? lastState.productName ?? null
    };
    if (typeof externalChangeCallback === "function") {
      externalChangeCallback(lastState);
    }
    return lastState;
  }

  // Resolves every known option code once so responses can be correlated by Product Id, shared with resolveRefs so a later selection reuses them.
  async function prefetchRefs() {
    const codes = optionCodes ?? [];
    if (codes.length && codes.every((code) => catalogRefs[code])) {
      return undefined;
    }
    if (!refsPrefetch) {
      refsPrefetch = codes.length
        ? getAddableProductRefs({ optionCodes: codes, transactionId }).then((result) => {
            Object.keys(result ?? {}).forEach((code) => {
              const refs = result[code];
              refsCache.set(code, refs);
              if (refs?.productId) {
                optionCodeByProductId.set(refs.productId, code);
              }
            });
          })
        : Promise.resolve();
    }
    return refsPrefetch;
  }

  // Catalog-derived refs win.
  async function resolveRefs(optionCode) {
    if (catalogRefs[optionCode]) {
      return catalogRefs[optionCode];
    }
    await prefetchRefs();
    if (refsCache.has(optionCode)) {
      return refsCache.get(optionCode);
    }
    const result = await getAddableProductRefs({ optionCodes: [optionCode], transactionId });
    const refs = result?.[optionCode] ?? null;
    refsCache.set(optionCode, refs);
    if (refs?.productId) {
      optionCodeByProductId.set(refs.productId, optionCode);
    }
    return refs;
  }

  // In shared mode reuses the native session.
  async function openContext(shared) {
    if (shared) {
      return shared;
    }
    const response = await callConfiguratorAction("load-instance", buildLoadInstancePayload({ transactionId, accountId }));
    const contextId = extractContextId(response);
    if (!contextId) {
      const violations = extractViolations(response);
      throw new Error(violations[0]?.message || "Could not open a configurator session for this transaction.");
    }
    return contextId;
  }

  // Shared mode reads the session.
  async function getState() {
    const shared = currentSharedContextId();
    const response = shared
      ? await callConfiguratorAction("get-instance", buildGetInstancePayload({ contextId: shared }))
      : await callConfigure(buildConfigureReadPayload({ transactionId, transactionLineId }));
    // Absorb first: the catalog supplies the same product->option mapping the Apex prefetch would.
    absorbCatalog(response);
    await Promise.all([prefetchRefs(), prefetchComponentCodes()]);
    return normalizeState(response);
  }

  // Commits an own-context session.
  async function commit(contextId, shared) {
    if (shared) {
      return null;
    }
    return callConfiguratorAction("save-instance", buildSaveInstancePayload({ contextId }));
  }

  function rejected(response) {
    // A mutation is only good if the server says so AND reports no blocking violation.
    return response?.success === false || extractViolations(response).length > 0;
  }

  function violationResult(response) {
    return {
      accepted: false,
      violations: extractViolations(response),
      state: lastState
    };
  }

  async function applySelection(stepKey, optionCode, selected) {
    // Resolved once per mutation so the add/save decision stays internally consistent even if the native session appears mid-call.
    const shared = currentSharedContextId();

    // The bundle structure is only learned from a catalog-bearing read.
    if (selected && !catalogRead) {
      await getState();
    }

    if (selected) {
      const refs = await resolveRefs(optionCode);
      if (!refs) {
        return {
          accepted: false,
          violations: [
            {
              recordId: optionCode,
              message: `"${optionCode}" has no active price/selling model on this transaction's pricebook and can't be added.`,
              category: "client"
            }
          ],
          state: lastState
        };
      }

      const contextId = await openContext(shared);
      const addResponse = await callConfiguratorAction(
        "add-nodes",
        buildAddLinePayload({
          contextId,
          transactionId,
          accountId,
          nodeRef: newNodeRef(),
          productId: refs.productId,
          pricebookEntryId: refs.pricebookEntryId,
          productSellingModelId: refs.productSellingModelId,
          quantity: 1,
          unitPrice: refs.unitPrice ? Number(refs.unitPrice) : undefined,
          // Together these promote the add from a loose sibling line to a real bundle component.
          parentLineId: resolvedParentLineId,
          productRelatedComponentId: refs.productRelatedComponentId,
          relationshipRef: newNodeRef()
        })
      );
      // Abandon the context without saving if the add was refused.
      if (rejected(addResponse)) {
        return violationResult(addResponse);
      }

      const saveResponse = await commit(contextId, shared);
      if (saveResponse && rejected(saveResponse)) {
        return violationResult(saveResponse);
      }

      const state = await getState();
      return { accepted: state.violations.length === 0, violations: state.violations, state };
    }

    const existingLine = lastState.lines.find((line) => line.optionCode === optionCode);
    if (!existingLine) {
      // Nothing this bridge knows of to remove - no-op, current state stands.
      return { accepted: true, violations: lastState.violations, state: lastState };
    }

    const contextId = await openContext(shared);
    const deleteResponse = await callConfiguratorAction("delete-nodes", buildDeleteNodePayload({ contextId, transactionId, accountId, nodeId: existingLine.id }));
    if (rejected(deleteResponse)) {
      return violationResult(deleteResponse);
    }

    const saveResponse = await commit(contextId, shared);
    if (saveResponse && rejected(saveResponse)) {
      return violationResult(saveResponse);
    }

    const state = await getState();
    return { accepted: state.violations.length === 0, violations: state.violations, state };
  }

  function onExternalChange(callback) {
    externalChangeCallback = callback;
  }

  return { getState, applySelection, onExternalChange };
}
