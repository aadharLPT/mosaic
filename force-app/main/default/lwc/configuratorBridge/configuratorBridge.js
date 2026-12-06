// Developed by Aadhar Agarwal
// Single seam between the viewer and RCA: payload builders, response parsers and bridge factories.

import callAction from "@salesforce/apex/ConfiguratorApiService.callAction";
import { createMockBridge } from "./mockBridge";
import { createRcaBridge } from "./rcaBridge";

// The only module allowed to call an RCA API.

export async function callConfiguratorAction(action, payload) {
  const responseJson = await callAction({ action, requestJson: JSON.stringify(payload) });
  return JSON.parse(responseJson);
}

// Kept as the read primitive - `configure` is the only action returning catalog data.
export async function callConfigure(payload) {
  return callConfiguratorAction("configure", payload);
}

// Shared options for every mutation call.
const CONFIGURATOR_OPTIONS = {
  executePricing: true,
  executeConfigurationRules: true,
  addDefaultConfiguration: true,
  returnProductCatalogData: false
};

// Generates a session-unique reference id for a node that does not exist yet.
export function newNodeRef() {
  const random = () => Math.random().toString(16).slice(2, 10);
  return `ref_${random()}_${random()}_${Date.now().toString(16)}`;
}

function withContext(contextId, accountId, extra) {
  const payload = {
    contextId,
    configuratorOptions: { ...CONFIGURATOR_OPTIONS },
    ...extra
  };
  if (accountId) {
    payload.qualificationContext = { accountId };
  }
  return payload;
}

// Opens a session.
export function buildLoadInstancePayload({ transactionId, accountId }) {
  const payload = {
    transactionId,
    configuratorOptions: { ...CONFIGURATOR_OPTIONS }
  };
  if (accountId) {
    payload.qualificationContext = { accountId };
  }
  return payload;
}

// Reads a session.
export function buildGetInstancePayload({ contextId }) {
  return { contextId };
}

// Persists a session's pending delta.
export function buildSaveInstancePayload({ contextId }) {
  return { contextId };
}

// The read path - `configure` accepts returnProductCatalogData: true, mutations do not.
export function buildConfigureReadPayload({ transactionId, transactionLineId }) {
  return {
    transactionId,
    transactionLineId,
    configuratorOptions: {
      executePricing: true,
      executeConfigurationRules: true,
      returnProductCatalogData: true
    }
  };
}

// Adds a new QuoteLineItem.
export function buildAddLinePayload({
  contextId,
  transactionId,
  accountId,
  nodeRef,
  productId,
  pricebookEntryId,
  productSellingModelId,
  quantity,
  unitPrice,
  parentLineId,
  productRelatedComponentId,
  relationshipRef
}) {
  const addedObject = {
    id: nodeRef,
    SalesTransactionItemSource: nodeRef,
    SalesTransactionItemParent: transactionId,
    businessObjectType: "QuoteLineItem",
    Product: productId,
    PricebookEntry: pricebookEntryId,
    Quantity: quantity ?? 1
  };
  if (productSellingModelId) {
    addedObject.ProductSellingModel = productSellingModelId;
  }
  if (unitPrice !== undefined && unitPrice !== null) {
    addedObject.UnitPrice = unitPrice;
  }

  const addedNodes = [{ path: [transactionId, nodeRef], addedObject }];

  if (parentLineId && productRelatedComponentId) {
    const relRef = relationshipRef ?? newNodeRef();
    addedNodes.push({
      path: [transactionId, nodeRef, relRef],
      addedObject: {
        id: relRef,
        MainItem: parentLineId,
        AssociatedItem: nodeRef,
        ProductRelatedComponent: productRelatedComponentId,
        ProductRelationshipType: null,
        AssociatedItemPricing: "NotIncludedInBundlePrice",
        AssociatedQuantScaleMethod: "Proportional",
        businessObjectType: "QuoteLineRelationship"
      }
    });
  }

  return withContext(contextId, accountId, { addedNodes });
}

// Deletes an existing line.
export function buildDeleteNodePayload({ contextId, transactionId, accountId, nodeId }) {
  return withContext(contextId, accountId, {
    deletedNodes: [{ path: [transactionId, nodeId] }]
  });
}

// Updates plain fields on an existing line, e.g. { Quantity: 5 }.
export function buildUpdateNodePayload({ contextId, transactionId, accountId, nodeId, updatedAttributes }) {
  return withContext(contextId, accountId, {
    updatedNodes: [{ path: [transactionId, nodeId], updatedAttributes }]
  });
}

export function extractContextId(response) {
  return response?.contextId ?? null;
}

// The Product2 Id of the bundle at the root of this session.
export function extractRootProductId(response) {
  return response?.catalogProducts?.[0]?.id ?? null;
}

// Flattens the configure response's bundle structure into everything needed to add a component, keyed by ProductCode.
export function extractCatalogComponents(response) {
  const refs = {};
  const groups = response?.catalogProducts?.[0]?.productComponentGroups ?? [];
  groups.forEach((group) => {
    (group.components ?? []).forEach((component) => {
      const code = component?.productCode;
      if (!code) {
        return;
      }
      refs[code] = {
        productId: component.id ?? null,
        pricebookEntryId: component.prices?.[0]?.pricebookEntryId ?? null,
        productSellingModelId: component.productSellingModelOptions?.[0]?.productSellingModelId ?? null,
        unitPrice: component.prices?.[0]?.unitPrice ?? null,
        productRelatedComponentId: component.productRelatedComponent?.id ?? null,
        groupCode: group.code ?? null
      };
    });
  });
  return refs;
}

// `configure` nests the tree under transactionContext and `get-instance` under transaction, both with the same shape.
function salesTransaction(response) {
  return response?.transactionContext?.SalesTransaction?.[0] ?? response?.transaction?.SalesTransaction?.[0] ?? null;
}

export function hasTransactionData(response) {
  return !!salesTransaction(response);
}

export function extractLines(response) {
  return salesTransaction(response)?.SalesTransactionItem ?? [];
}

// The bundle line this session is about.
export function findRootLineId(response, transactionLineId, rootProductId) {
  const lines = extractLines(response);
  if (typeof transactionLineId === "string" && transactionLineId.startsWith("0QL")) {
    return lines.some((line) => line.id === transactionLineId) ? transactionLineId : null;
  }
  if (!rootProductId) {
    return null;
  }
  const root = lines.find((line) => line.Product === rootProductId && !isComponentLine(line));
  return root?.id ?? null;
}

function isComponentLine(line) {
  return (line?.LineItemPath ?? "").includes("/");
}

// The attribute values already saved on the configured line, keyed by AttributeDefinition Id.
export function extractAttributeValues(response, rootLineId) {
  const values = {};
  if (!rootLineId) {
    return values;
  }
  // The bundle line and its components.
  const rootLine = extractLines(response).find((line) => line?.id === rootLineId);
  const lines = [rootLine, ...extractComponentLines(response, rootLineId)];
  lines.forEach((line) => {
    (line?.SalesTransactionItemAttribute ?? []).forEach((attribute) => {
      const attributeId = attribute?.AttributeKey;
      if (!attributeId) {
        return;
      }
      const value = attribute.AttributePicklistValue ?? attribute.AttributeValue;
      if (value !== null && value !== undefined) {
        values[attributeId] = value;
      }
    });
  });
  return values;
}

// Each attribute's default value, keyed by AttributeDefinition Id.
export function extractAttributeDefaults(response, rootLineId) {
  const defaults = {};
  const product = response?.catalogProducts?.[0];

  const collect = (categories) =>
    (categories ?? []).forEach((category) => {
      (category?.attributes ?? []).forEach((attribute) => {
        const attributeId = attribute?.id;
        const value = attribute?.defaultValue;
        if (!attributeId || value === null || value === undefined || value === "") {
          return;
        }
        const match = (attribute.attributePicklist?.values ?? []).find((option) => option?.textValue === value || option?.name === value || option?.displayValue === value);
        defaults[attributeId] = match?.id ?? value;
      });
    });

  // The bundle's own attributes always apply, since the bundle is always on the configuration.
  collect(product?.attributeCategories);

  // A component's attributes only mean something once that component is on the configuration.
  const selectedProductIds = new Set(
    extractComponentLines(response, rootLineId)
      .map((line) => line?.Product)
      .filter(Boolean)
  );
  (product?.productComponentGroups ?? []).forEach((group) => {
    (group?.components ?? []).forEach((component) => {
      if (selectedProductIds.has(component?.id)) {
        collect(component?.attributeCategories);
      }
    });
  });

  return defaults;
}

export function extractComponentLines(response, rootLineId) {
  if (!rootLineId) {
    return [];
  }
  const prefix = `${rootLineId}/`;
  return extractLines(response).filter((line) => {
    if (line?.id === rootLineId) {
      return false;
    }
    if (typeof line?.LineItemPath === "string") {
      return line.LineItemPath.startsWith(prefix);
    }
    return (line?.SalesTrxnItemRelationship ?? []).some((relationship) => relationship?.MainItem === rootLineId);
  });
}

export function extractTotalAmount(response) {
  return salesTransaction(response)?.TotalAmount ?? null;
}

// The configured product's display name, from RCA's catalog so no product name is ever a literal here.
export function extractProductName(response) {
  const product = response?.catalogProducts?.[0];
  return product?.name ?? product?.productName ?? null;
}

// Collects every failure signal, of which there are three differently-shaped kinds and none is the whole answer on its own.
export function extractViolations(response) {
  const violations = [];
  const collect = (map) => {
    Object.keys(map ?? {}).forEach((recordId) => {
      (map[recordId] || []).forEach((entry) => {
        if (entry.messageType === "error") {
          violations.push({
            recordId,
            message: entry.message,
            category: entry.category
          });
        }
      });
    });
  };
  collect(response?.messages);
  collect(response?.configuratorMessages);
  (response?.errors ?? []).forEach((error) => {
    violations.push({
      recordId: error?.code ?? "transaction",
      message: error?.message || error?.code || "Unknown transaction-level error.",
      category: "transaction"
    });
  });
  return violations;
}

// Digs a configurator context id out of the native Data Manager's contextMetadata output.
export function findSharedContextId(contextMetadata) {
  if (!contextMetadata) {
    return null;
  }
  const source = typeof contextMetadata === "string" ? safeParse(contextMetadata) : contextMetadata;
  if (!source || typeof source !== "object") {
    return null;
  }
  const candidates = [source.contextId, source.transactionContextId, source.id, source.context?.contextId, source.contextMetadata?.contextId];
  // A configurator context id is a long opaque token, not a Salesforce record id.
  return candidates.find((v) => typeof v === "string" && v.length > 20) ?? null;
}

function safeParse(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

export function createBridge({ useMock, viewerConfig, transactionId, transactionLineId, accountId, sharedContextId, getSharedContextId }) {
  if (useMock) {
    return createMockBridge(viewerConfig);
  }
  // The option catalog is passed through so RcaBridge can correlate response lines by Product Id.
  const optionCodes = (viewerConfig?.steps ?? []).flatMap((step) => (step.options ?? []).map((option) => option.optionCode));
  // AccountId feeds the optional qualificationContext.
  return createRcaBridge({
    transactionId,
    transactionLineId,
    optionCodes,
    // The bundle's own code, the only mapping available before the line is persisted.
    frameOptionCode: viewerConfig?.frame?.optionCode ?? null,
    accountId,
    sharedContextId,
    getSharedContextId
  });
}

export { createMockBridge, createRcaBridge };
