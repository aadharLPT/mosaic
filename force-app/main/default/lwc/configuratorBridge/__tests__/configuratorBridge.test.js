// Developed by Aadhar Agarwal
// Jest tests for the configuratorBridge payload builders and response parsers.

import {
  findSharedContextId,
  buildLoadInstancePayload,
  buildGetInstancePayload,
  buildSaveInstancePayload,
  buildConfigureReadPayload,
  buildAddLinePayload,
  buildDeleteNodePayload,
  buildUpdateNodePayload,
  newNodeRef,
  extractContextId,
  extractLines,
  extractTotalAmount,
  extractViolations,
  hasTransactionData
} from "c/configuratorBridge";

jest.mock("@salesforce/apex/ConfiguratorApiService.callAction", () => ({ default: jest.fn() }), { virtual: true });

describe("c-configurator-bridge payload builders", () => {
  it("load-instance takes transactionId only - transactionLineId is a JSON_PARSER_ERROR here", () => {
    const payload = buildLoadInstancePayload({ transactionId: "0Q0xxx" });

    expect(payload.transactionId).toBe("0Q0xxx");
    expect(payload.transactionLineId).toBeUndefined();
    expect(payload.configuratorOptions.executePricing).toBe(true);
    expect(payload.configuratorOptions.executeConfigurationRules).toBe(true);
    // The org rejects `true` outright on any call carrying it alongside a mutation.
    expect(payload.configuratorOptions.returnProductCatalogData).toBe(false);
  });

  it("load-instance includes qualificationContext only when an accountId is supplied", () => {
    expect(buildLoadInstancePayload({ transactionId: "0Q0" }).qualificationContext).toBeUndefined();
    expect(buildLoadInstancePayload({ transactionId: "0Q0", accountId: "001a" }).qualificationContext).toEqual({ accountId: "001a" });
  });

  it("get-instance and save-instance take contextId only", () => {
    expect(buildGetInstancePayload({ contextId: "ctx-1" })).toEqual({ contextId: "ctx-1" });
    expect(buildSaveInstancePayload({ contextId: "ctx-1" })).toEqual({ contextId: "ctx-1" });
  });

  it("the configure read path DOES request catalog data - only mutations may not", () => {
    const payload = buildConfigureReadPayload({
      transactionId: "0Q0xxx",
      transactionLineId: "0QLxxx"
    });
    expect(payload.transactionLineId).toBe("0QLxxx");
    expect(payload.configuratorOptions.returnProductCatalogData).toBe(true);
  });

  it("add-line path leaf is the NEW node's own ref, with parentage in SalesTransactionItemParent", () => {
    const payload = buildAddLinePayload({
      contextId: "ctx-1",
      transactionId: "0Q0xxx",
      nodeRef: "ref_new",
      productId: "01txxx",
      pricebookEntryId: "01uxxx",
      productSellingModelId: "0jPxxx",
      quantity: 1,
      unitPrice: 899
    });

    const node = payload.addedNodes[0];
    expect(node.path).toEqual(["0Q0xxx", "ref_new"]);
    expect(node.addedObject.id).toBe("ref_new");
    expect(node.addedObject.SalesTransactionItemSource).toBe("ref_new");
    expect(node.addedObject.SalesTransactionItemParent).toBe("0Q0xxx");
    expect(node.addedObject.businessObjectType).toBe("QuoteLineItem");
    expect(node.addedObject.Product).toBe("01txxx");
    expect(node.addedObject.UnitPrice).toBe(899);
  });

  it("add-line omits optional ids rather than sending nulls", () => {
    const payload = buildAddLinePayload({
      contextId: "ctx-1",
      transactionId: "0Q0xxx",
      nodeRef: "ref_new",
      productId: "01txxx",
      pricebookEntryId: "01uxxx"
    });
    const { addedObject } = payload.addedNodes[0];
    expect("ProductSellingModel" in addedObject).toBe(false);
    expect("UnitPrice" in addedObject).toBe(false);
    expect(addedObject.Quantity).toBe(1);
  });

  it("delete-node addresses an EXISTING record, so its path leaf is the real id", () => {
    const payload = buildDeleteNodePayload({
      contextId: "ctx-1",
      transactionId: "0Q0xxx",
      nodeId: "0QLreal"
    });
    expect(payload.deletedNodes).toEqual([{ path: ["0Q0xxx", "0QLreal"] }]);
    expect(payload.contextId).toBe("ctx-1");
  });

  it("update-node carries updatedAttributes against an existing record id", () => {
    const payload = buildUpdateNodePayload({
      contextId: "ctx-1",
      transactionId: "0Q0xxx",
      nodeId: "0QLreal",
      updatedAttributes: { Quantity: 5 }
    });
    expect(payload.updatedNodes).toEqual([{ path: ["0Q0xxx", "0QLreal"], updatedAttributes: { Quantity: 5 } }]);
  });

  it("newNodeRef generates distinct ref_-prefixed ids", () => {
    const a = newNodeRef();
    const b = newNodeRef();
    expect(a).toMatch(/^ref_/);
    expect(a).not.toBe(b);
  });
});

describe("c-configurator-bridge response extractors", () => {
  it("extracts the contextId from a load-instance response", () => {
    expect(extractContextId({ contextId: "ctx-1" })).toBe("ctx-1");
    expect(extractContextId({})).toBeNull();
  });

  it("reads the tree from configure's transactionContext AND get-instance's transaction", () => {
    const fromConfigure = {
      transactionContext: {
        SalesTransaction: [{ TotalAmount: 10, SalesTransactionItem: [{ id: "0QL1" }] }]
      }
    };
    const fromGetInstance = {
      transaction: {
        SalesTransaction: [{ TotalAmount: 20, SalesTransactionItem: [{ id: "0QL1" }, { id: "0QL2" }] }]
      }
    };

    expect(extractLines(fromConfigure)).toHaveLength(1);
    expect(extractTotalAmount(fromConfigure)).toBe(10);
    expect(extractLines(fromGetInstance)).toHaveLength(2);
    expect(extractTotalAmount(fromGetInstance)).toBe(20);
    expect(extractLines({})).toEqual([]);
    expect(extractTotalAmount({})).toBeNull();
  });

  it("hasTransactionData distinguishes a real payload from an empty failure response", () => {
    expect(hasTransactionData({ transactionContext: { SalesTransaction: [{}] } })).toBe(true);
    expect(hasTransactionData({ transaction: { SalesTransaction: [{}] } })).toBe(true);
    expect(hasTransactionData({ transactionContext: {} })).toBe(false);
    expect(hasTransactionData({})).toBe(false);
  });

  it("extracts only error-type entries from configure's `messages`", () => {
    const violations = extractViolations({
      success: true,
      errors: [],
      messages: {
        "0QL1": [
          { messageType: "error", message: "Too many.", category: "configurationrules" },
          { messageType: "info", message: "FYI only." }
        ]
      }
    });
    expect(violations).toEqual([{ recordId: "0QL1", message: "Too many.", category: "configurationrules" }]);
  });

  it("also reads `configuratorMessages` - the stateful actions name the same map differently", () => {
    const violations = extractViolations({
      success: true,
      errors: [],
      configuratorMessages: {
        "0Q0xxx": [{ messageType: "error", message: "Pricing blew up.", category: "pricing" }]
      }
    });
    expect(violations).toEqual([{ recordId: "0Q0xxx", message: "Pricing blew up.", category: "pricing" }]);
  });

  it("also extracts top-level errors[] - a hard failure puts the real message only there", () => {
    const violations = extractViolations({
      success: false,
      errors: [{ code: "CONTEXT_MUTATION_FAILED", message: "invalid node path" }],
      messages: {},
      transactionContext: {}
    });
    expect(violations).toEqual([
      {
        recordId: "CONTEXT_MUTATION_FAILED",
        message: "invalid node path",
        category: "transaction"
      }
    ]);
  });

  it("falls back to a readable message when a top-level error has no message field", () => {
    expect(extractViolations({ errors: [{ code: "SOME_CODE" }] })[0].message).toBe("SOME_CODE");
  });

  it("combines all three signals when present together", () => {
    expect(
      extractViolations({
        messages: { "0QL1": [{ messageType: "error", message: "Rule broken.", category: "rules" }] },
        configuratorMessages: {
          "0QL2": [{ messageType: "error", message: "Other rule.", category: "rules" }]
        },
        errors: [{ code: "SOME_CODE", message: "Hard failure." }]
      })
    ).toHaveLength(3);
  });

  it("returns no violations for a clean response", () => {
    expect(extractViolations({ success: true })).toEqual([]);
  });
});

describe("findSharedContextId", () => {
  const REAL = "0000000r24tq18g00291787378933940c96de91379f44ac29905ee96716e84a3";

  it("finds a context id under any of the plausible keys", () => {
    expect(findSharedContextId({ contextId: REAL })).toBe(REAL);
    expect(findSharedContextId({ transactionContextId: REAL })).toBe(REAL);
    expect(findSharedContextId({ id: REAL })).toBe(REAL);
    expect(findSharedContextId({ context: { contextId: REAL } })).toBe(REAL);
  });

  it("parses a JSON string, since flow outputs can arrive serialized", () => {
    expect(findSharedContextId(JSON.stringify({ contextId: REAL }))).toBe(REAL);
  });

  it("returns null rather than guessing when nothing usable is present", () => {
    expect(findSharedContextId(null)).toBeNull();
    expect(findSharedContextId(undefined)).toBeNull();
    expect(findSharedContextId({})).toBeNull();
    expect(findSharedContextId("not json")).toBeNull();
    expect(findSharedContextId({ somethingElse: "abc" })).toBeNull();
  });

  it("ignores short values - a record id is not a configurator context id", () => {
    expect(findSharedContextId({ contextId: "0QLhg000000CDxZGAW" })).toBeNull();
  });
});
