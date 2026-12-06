// Developed by Aadhar Agarwal
// Jest tests for RcaBridge.

import { createRcaBridge } from "c/configuratorBridge";
import callAction from "@salesforce/apex/ConfiguratorApiService.callAction";
import getAddableProductRefs from "@salesforce/apex/ProductConfigProvider.getAddableProductRefs";
import getComponentOptionCodes from "@salesforce/apex/ProductConfigProvider.getComponentOptionCodes";

jest.mock("@salesforce/apex/ConfiguratorApiService.callAction", () => ({ default: jest.fn() }), { virtual: true });
jest.mock("@salesforce/apex/ProductConfigProvider.getAddableProductRefs", () => ({ default: jest.fn() }), { virtual: true });
jest.mock("@salesforce/apex/ProductConfigProvider.getComponentOptionCodes", () => ({ default: jest.fn() }), { virtual: true });

const REFS = {
  "M-CMP-1U": {
    productId: "01tCMP",
    pricebookEntryId: "01uCMP",
    productSellingModelId: "0jP",
    unitPrice: "899"
  }
};

// The bundle structure as `configure` returns it, whose component carries the ProductRelatedComponent id that makes an add a real component.
const CATALOG_ROOT = {
  id: "01tFRAME",
  productCode: "FRAME-TWR",
  productComponentGroups: [
    {
      code: "COMPUTE",
      components: [
        {
          productCode: "M-CMP-1U",
          id: "01tCMP",
          prices: [{ pricebookEntryId: "01uCMP", unitPrice: 899 }],
          productSellingModelOptions: [{ productSellingModelId: "0jP" }],
          productRelatedComponent: { id: "0dSCMP" }
        }
      ]
    }
  ]
};

// The bundle line every component hangs off.
const ROOT_LINE = "0QLroot";

function configureRead({ lines = [], messages = {}, total = 199.98, catalog = true } = {}) {
  const rootItem = {
    id: ROOT_LINE,
    Product: CATALOG_ROOT.id,
    ProductCode: "FRAME-TWR",
    LineItemPath: ROOT_LINE
  };
  const componentItems = lines.map((line) => ({
    LineItemPath: `${ROOT_LINE}/${line.id}`,
    ...line
  }));
  const body = {
    transactionContext: {
      SalesTransaction: [{ TotalAmount: total, SalesTransactionItem: [rootItem, ...componentItems] }]
    },
    messages,
    success: true,
    errors: []
  };
  if (catalog) {
    body.catalogProducts = [CATALOG_ROOT];
  }
  return JSON.stringify(body);
}

const loadOk = (contextId = "ctx-1") => JSON.stringify({ contextId, success: true, errors: [], configuratorMessages: {} });
const mutationOk = () => JSON.stringify({ success: true, errors: [], configuratorMessages: {} });
const saveOk = () => JSON.stringify({ success: true, errors: [] });

// Routes each mocked call by action name, so tests describe intent rather than call order.
function routeActions({ load = loadOk(), mutation = mutationOk(), save = saveOk(), read }) {
  callAction.mockImplementation(({ action }) => {
    if (action === "load-instance") return Promise.resolve(load);
    if (action === "save-instance") return Promise.resolve(save);
    if (action === "configure") return Promise.resolve(read);
    return Promise.resolve(mutation);
  });
}

const callsFor = (action) => callAction.mock.calls.filter(([arg]) => arg.action === action).map(([arg]) => JSON.parse(arg.requestJson));

describe("c-configurator-bridge RcaBridge", () => {
  beforeEach(() => {
    callAction.mockReset();
    getAddableProductRefs.mockReset();
    getAddableProductRefs.mockResolvedValue(REFS);
    getComponentOptionCodes.mockReset();
    getComponentOptionCodes.mockResolvedValue({});
  });

  it("throws without a transactionId", () => {
    expect(() => createRcaBridge({})).toThrow();
  });

  it("getState reads through configure and normalizes lines and total", async () => {
    routeActions({
      read: configureRead({
        lines: [{ id: "0QL1", ProductCode: "M-CMP-1U", Quantity: 1, Subtotal: 99.99 }]
      })
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE });
    const state = await bridge.getState();

    expect(state.lines).toEqual([{ id: "0QL1", optionCode: "M-CMP-1U", quantity: 1, subtotal: 99.99 }]);
    expect(state.totalAmount).toBe(199.98);
  });

  it("applySelection(true) runs load-instance -> add-nodes -> save-instance, then re-reads", async () => {
    routeActions({
      read: configureRead({ lines: [{ id: "0QLnew", Product: "01tCMP", Quantity: 1 }] })
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    const result = await bridge.applySelection("Compute", "M-CMP-1U", true);

    // The leading configure is the one-time catalog read that yields the bundle structure.
    expect(callAction.mock.calls.map(([a]) => a.action)).toEqual(["configure", "load-instance", "add-nodes", "save-instance", "configure"]);
    expect(result.accepted).toBe(true);
    expect(result.state.lines[0].optionCode).toBe("M-CMP-1U");
  });

  describe("scoping to the configured bundle line", () => {
    // The response lists every line on the quote, flat.
    function twoRacksRead() {
      return JSON.stringify({
        transactionContext: {
          SalesTransaction: [
            {
              TotalAmount: 1,
              SalesTransactionItem: [
                { id: ROOT_LINE, Product: "01tFRAME", LineItemPath: ROOT_LINE },
                {
                  id: "0QLmine",
                  ProductCode: "M-CMP-1U",
                  LineItemPath: `${ROOT_LINE}/0QLmine`
                },
                { id: "0QLother", Product: "01tFRAME", LineItemPath: "0QLother" },
                {
                  id: "0QLtheirs",
                  ProductCode: "M-CMP-1U",
                  LineItemPath: "0QLother/0QLtheirs"
                }
              ]
            }
          ]
        },
        catalogProducts: [CATALOG_ROOT],
        messages: {},
        success: true,
        errors: []
      });
    }

    it("renders only this line's components, not another rack's", async () => {
      routeActions({ read: twoRacksRead() });

      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: ROOT_LINE
      });
      const state = await bridge.getState();

      expect(state.lines.map((line) => line.id)).toEqual(["0QLmine"]);
    });

    it("renders nothing selected when the bundle line is not persisted yet", async () => {
      // Configuring straight from the product catalog: the flow supplies a synthetic ref_ and no line exists.
      routeActions({ read: twoRacksRead() });

      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: "ref_not_saved_yet"
      });
      const state = await bridge.getState();

      // The catalog root matches two lines.
      expect(state.lines.every((line) => line.id !== "0QLtheirs")).toBe(true);
    });
  });

  it("reads the catalog only ONCE, not before every selection", async () => {
    routeActions({ read: configureRead({ lines: [] }) });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    await bridge.applySelection("Compute", "M-CMP-1U", true);
    const afterFirst = callsFor("configure").length;
    await bridge.applySelection("Compute", "M-CMP-1U", true);

    // Only the post-mutation re-read is added by the second selection, never another pre-read.
    expect(callsFor("configure").length).toBe(afterFirst + 1);
  });

  it("add-nodes path leaf is the NEW node's own ref, never the parent id", async () => {
    // Passing the parent line id as the path leaf makes save-instance fail.
    routeActions({ read: configureRead({ lines: [] }) });

    const bridge = createRcaBridge({
      transactionId: "0Q0xxx",
      transactionLineId: "0QLparent",
      optionCodes: ["M-CMP-1U"]
    });
    await bridge.applySelection("Compute", "M-CMP-1U", true);

    const [payload] = callsFor("add-nodes");
    const node = payload.addedNodes[0];
    expect(node.path).toHaveLength(2);
    expect(node.path[0]).toBe("0Q0xxx");
    expect(node.path[1]).toBe(node.addedObject.id);
    expect(node.path[1]).not.toBe("0QLparent");
    expect(node.addedObject.id).toMatch(/^ref_/);
    expect(node.addedObject.SalesTransactionItemSource).toBe(node.addedObject.id);
    expect(node.addedObject.SalesTransactionItemParent).toBe("0Q0xxx");
  });

  it("never sends returnProductCatalogData true on a mutation - the org rejects it outright", async () => {
    routeActions({ read: configureRead({ lines: [] }) });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    await bridge.applySelection("Compute", "M-CMP-1U", true);

    ["load-instance", "add-nodes"].forEach((action) => {
      callsFor(action).forEach((payload) => {
        expect(payload.configuratorOptions.returnProductCatalogData).toBe(false);
      });
    });
  });

  it("opens a FRESH context per mutation and saves each exactly once", async () => {
    // Save-instance does not clear the context's pending delta.
    let n = 0;
    callAction.mockImplementation(({ action }) => {
      if (action === "load-instance") {
        n += 1;
        return Promise.resolve(loadOk(`ctx-${n}`));
      }
      if (action === "save-instance") return Promise.resolve(saveOk());
      if (action === "configure") {
        return Promise.resolve(configureRead({ lines: [{ id: "0QL1", Product: "01tCMP" }] }));
      }
      return Promise.resolve(mutationOk());
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    await bridge.applySelection("Compute", "M-CMP-1U", true);
    await bridge.applySelection("Compute", "M-CMP-1U", false);

    expect(callsFor("load-instance")).toHaveLength(2);
    const savedContexts = callsFor("save-instance").map((p) => p.contextId);
    expect(savedContexts).toEqual(["ctx-1", "ctx-2"]);
    expect(new Set(savedContexts).size).toBe(savedContexts.length); // no context saved twice
  });

  it("does NOT save when add-nodes is refused - nothing is persisted", async () => {
    routeActions({
      mutation: JSON.stringify({
        success: false,
        errors: [{ code: "CONTEXT_MUTATION_FAILED", message: "invalid node path" }],
        configuratorMessages: {}
      }),
      read: configureRead({ lines: [] })
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    const result = await bridge.applySelection("Compute", "M-CMP-1U", true);

    expect(callsFor("save-instance")).toHaveLength(0);
    expect(result.accepted).toBe(false);
    expect(result.violations[0].message).toBe("invalid node path");
  });

  it("treats an error-type configuratorMessage as a blocking violation, despite success:true", async () => {
    routeActions({
      mutation: JSON.stringify({
        success: true,
        errors: [],
        configuratorMessages: {
          "0QL1": [{ messageType: "error", message: "Too many.", category: "configurationrules" }]
        }
      }),
      read: configureRead({ lines: [] })
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    const result = await bridge.applySelection("Compute", "M-CMP-1U", true);

    expect(result.accepted).toBe(false);
    expect(result.violations).toEqual([{ recordId: "0QL1", message: "Too many.", category: "configurationrules" }]);
    expect(callsFor("save-instance")).toHaveLength(0);
  });

  it("applySelection(false) deletes by the line's REAL record id", async () => {
    callAction.mockImplementation(({ action }) => {
      if (action === "load-instance") return Promise.resolve(loadOk());
      if (action === "save-instance") return Promise.resolve(saveOk());
      if (action === "configure") {
        return Promise.resolve(callsFor("delete-nodes").length ? configureRead({ lines: [] }) : configureRead({ lines: [{ id: "0QL9", ProductCode: "M-CMP-1U" }] }));
      }
      return Promise.resolve(mutationOk());
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE });
    await bridge.getState();
    const result = await bridge.applySelection("Compute", "M-CMP-1U", false);

    const [payload] = callsFor("delete-nodes");
    expect(payload.deletedNodes[0].path).toEqual(["0Q0xxx", "0QL9"]);
    expect(result.state.lines).toEqual([]);
  });

  it("applySelection(false) is a no-op when no known line matches", async () => {
    routeActions({ read: configureRead({ lines: [] }) });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE });
    const result = await bridge.applySelection("Compute", "M-CMP-1U", false);

    expect(callAction).not.toHaveBeenCalled();
    expect(result.accepted).toBe(true);
  });

  it("rejects client-side when the option is neither a bundle component nor otherwise addable", async () => {
    getAddableProductRefs.mockResolvedValue({});
    routeActions({ read: configureRead({ lines: [], catalog: false }) });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE });
    const result = await bridge.applySelection("Compute", "M-CMP-1U", true);

    expect(callsFor("add-nodes")).toHaveLength(0);
    expect(result.accepted).toBe(false);
    expect(result.violations[0].recordId).toBe("M-CMP-1U");
  });

  it("surfaces a failure to open a session rather than proceeding blindly", async () => {
    routeActions({
      load: JSON.stringify({
        success: false,
        errors: [{ message: "Specify a valid Transaction ID and try again." }]
      }),
      read: configureRead({ lines: [] })
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    await expect(bridge.applySelection("Compute", "M-CMP-1U", true)).rejects.toThrow(/Specify a valid Transaction ID/);
    expect(callsFor("add-nodes")).toHaveLength(0);
  });

  it("correlates an added line by Product Id, since added lines can carry a null ProductCode", async () => {
    routeActions({
      read: configureRead({
        lines: [{ id: "ref_new", Product: "01tCMP", ProductCode: null, Quantity: 1 }]
      })
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    const state = await bridge.getState();

    expect(state.lines[0].optionCode).toBe("M-CMP-1U");
  });

  it("falls back to ProductCode for pre-existing lines outside the option catalog", async () => {
    getAddableProductRefs.mockResolvedValue({});
    routeActions({
      read: configureRead({ lines: [{ id: "0QL1", Product: "01tOther", ProductCode: "LEGACY" }] })
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    const state = await bridge.getState();

    expect(state.lines[0].optionCode).toBe("LEGACY");
  });

  it("a response with no transaction data keeps the last known-good lines instead of blanking the scene", async () => {
    let call = 0;
    callAction.mockImplementation(({ action }) => {
      if (action !== "configure") return Promise.resolve(loadOk());
      call += 1;
      return Promise.resolve(
        call === 1
          ? configureRead({ lines: [{ id: "0QL9", ProductCode: "M-CMP-1U", Quantity: 1 }] })
          : JSON.stringify({
              transactionContext: {},
              errors: [{ code: "SOME_FAILURE", message: "boom" }],
              messages: {},
              success: false
            })
      );
    });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE });
    const good = await bridge.getState();
    expect(good.lines).toHaveLength(1);

    const failed = await bridge.getState();
    expect(failed.lines).toEqual(good.lines);
    expect(failed.violations).toEqual([{ recordId: "SOME_FAILURE", message: "boom", category: "transaction" }]);
  });

  it("omits qualificationContext when no accountId is supplied, and includes it when it is", async () => {
    routeActions({ read: configureRead({ lines: [] }) });

    const withoutAccount = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE, optionCodes: ["M-CMP-1U"] });
    await withoutAccount.applySelection("Compute", "M-CMP-1U", true);
    expect(callsFor("load-instance")[0].qualificationContext).toBeUndefined();

    callAction.mockClear();
    const withAccount = createRcaBridge({
      transactionId: "0Q0xxx",
      optionCodes: ["M-CMP-1U"],
      accountId: "001acct"
    });
    await withAccount.applySelection("Compute", "M-CMP-1U", true);
    expect(callsFor("load-instance")[0].qualificationContext).toEqual({ accountId: "001acct" });
  });

  describe("shared session (joined to the native Data Manager's context)", () => {
    const SHARED = "native-ctx-0000000r24tq18g0029";

    function routeShared({ lines = [] } = {}) {
      callAction.mockImplementation(({ action }) => {
        if (action === "get-instance") {
          return Promise.resolve(
            JSON.stringify({
              transaction: {
                SalesTransaction: [
                  {
                    TotalAmount: 42,
                    SalesTransactionItem: [
                      { id: ROOT_LINE, Product: "01tFRAME", LineItemPath: ROOT_LINE },
                      ...lines.map((line) => ({
                        LineItemPath: `${ROOT_LINE}/${line.id}`,
                        ...line
                      }))
                    ]
                  }
                ]
              },
              success: true,
              errors: []
            })
          );
        }
        // Answered so the own-session leg still works in the late-arrival test below.
        if (action === "load-instance") return Promise.resolve(loadOk());
        if (action === "save-instance") return Promise.resolve(saveOk());
        if (action === "configure") return Promise.resolve(configureRead({ lines }));
        return Promise.resolve(mutationOk());
      });
    }

    it("never opens its own session - it reuses the supplied context", async () => {
      routeShared();
      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: ROOT_LINE,
        optionCodes: ["M-CMP-1U"],
        sharedContextId: SHARED
      });
      await bridge.applySelection("Compute", "M-CMP-1U", true);

      expect(callsFor("load-instance")).toHaveLength(0);
      expect(callsFor("add-nodes")[0].contextId).toBe(SHARED);
    });

    it("does NOT save - the native Save & Exit owns the commit", async () => {
      routeShared();
      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: ROOT_LINE,
        optionCodes: ["M-CMP-1U"],
        sharedContextId: SHARED
      });
      await bridge.applySelection("Compute", "M-CMP-1U", true);

      expect(callsFor("save-instance")).toHaveLength(0);
    });

    it("reads the SESSION via get-instance, not the database via configure", async () => {
      // Changes are uncommitted in the native context, so a configure read would not see them.
      routeShared({ lines: [{ id: "ref_pending", Product: "01tCMP" }] });
      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: ROOT_LINE,
        optionCodes: ["M-CMP-1U"],
        sharedContextId: SHARED
      });
      const state = await bridge.getState();

      expect(callsFor("configure")).toHaveLength(0);
      expect(callsFor("get-instance")[0]).toEqual({ contextId: SHARED });
      expect(state.lines[0].optionCode).toBe("M-CMP-1U");
      expect(state.totalAmount).toBe(42);
    });

    it("picks up a session id that only appears AFTER construction", async () => {
      // The Data Manager fills its flow outputs after first render.
      routeShared();
      let live = null;
      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: ROOT_LINE,
        optionCodes: ["M-CMP-1U"],
        getSharedContextId: () => live
      });

      // Nothing available yet -> own session.
      await bridge.applySelection("Compute", "M-CMP-1U", true);
      expect(callsFor("load-instance").length).toBeGreaterThan(0);

      // The Data Manager publishes its context; the very next call must use it.
      callAction.mockClear();
      live = SHARED;
      await bridge.applySelection("Compute", "M-CMP-1U", true);

      expect(callsFor("load-instance")).toHaveLength(0);
      expect(callsFor("add-nodes")[0].contextId).toBe(SHARED);
      expect(callsFor("save-instance")).toHaveLength(0);
    });

    it("deletes within the shared session too", async () => {
      routeShared({ lines: [{ id: "0QL9", ProductCode: "M-CMP-1U" }] });
      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: ROOT_LINE,
        sharedContextId: SHARED
      });
      await bridge.getState();
      await bridge.applySelection("Compute", "M-CMP-1U", false);

      expect(callsFor("delete-nodes")[0].contextId).toBe(SHARED);
      expect(callsFor("save-instance")).toHaveLength(0);
      expect(callsFor("load-instance")).toHaveLength(0);
    });
  });

  it("caches Apex-resolved refs across repeated selections when there is no catalog to read", async () => {
    routeActions({ read: configureRead({ lines: [], catalog: false }) });

    const bridge = createRcaBridge({ transactionId: "0Q0xxx", transactionLineId: ROOT_LINE });
    await bridge.applySelection("Compute", "M-CMP-1U", true);
    await bridge.applySelection("Compute", "M-CMP-1U", true);

    expect(getAddableProductRefs).toHaveBeenCalledTimes(1);
  });

  describe("bundle components", () => {
    // An option is a component of the bundle.
    const bundleBridge = () =>
      createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: "0QLframe",
        optionCodes: ["M-CMP-1U"]
      });

    it("adds a QuoteLineRelationship alongside the line, tying it to the parent bundle", async () => {
      routeActions({ read: configureRead({ lines: [] }) });

      await bundleBridge().applySelection("Compute", "M-CMP-1U", true);

      const [payload] = callsFor("add-nodes");
      expect(payload.addedNodes).toHaveLength(2);

      const [line, rel] = payload.addedNodes;
      expect(rel.addedObject.businessObjectType).toBe("QuoteLineRelationship");
      expect(rel.addedObject.MainItem).toBe("0QLframe");
      expect(rel.addedObject.AssociatedItem).toBe(line.addedObject.id);
      expect(rel.addedObject.ProductRelatedComponent).toBe("0dSCMP");
      // The relationship node's path nests under the line it relates.
      expect(rel.path).toEqual(["0Q0xxx", line.addedObject.id, rel.addedObject.id]);
    });

    it("sources the component's ids from RCA's catalog rather than the Apex lookup", async () => {
      routeActions({ read: configureRead({ lines: [] }) });

      await bundleBridge().applySelection("Compute", "M-CMP-1U", true);

      const [{ addedObject }] = callsFor("add-nodes")[0].addedNodes;
      expect(addedObject.Product).toBe("01tCMP");
      expect(addedObject.PricebookEntry).toBe("01uCMP");
      expect(addedObject.UnitPrice).toBe(899);
      expect(getAddableProductRefs).not.toHaveBeenCalled();
    });

    it("resolves the parent line from the catalog root when transactionLineId is a synthetic ref", async () => {
      // Adding a brand-new product hands the flow a `ref_`.
      routeActions({ read: configureRead({ lines: [] }) });

      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: "ref_15417778_87a5_43b4",
        optionCodes: ["M-CMP-1U"]
      });
      await bridge.applySelection("Compute", "M-CMP-1U", true);

      // Found by matching the catalog's root product, not by the unusable ref_ value.
      const rel = callsFor("add-nodes")[0].addedNodes[1];
      expect(rel.addedObject.MainItem).toBe(ROOT_LINE);
    });

    it("degrades to a single node when the product is not a bundle", async () => {
      // A plain product has no component structure; a top-level line is the correct result.
      routeActions({ read: configureRead({ lines: [], catalog: false }) });

      const bridge = createRcaBridge({
        transactionId: "0Q0xxx",
        transactionLineId: "0QLframe",
        optionCodes: ["M-CMP-1U"]
      });
      await bridge.applySelection("Compute", "M-CMP-1U", true);

      expect(callsFor("add-nodes")[0].addedNodes).toHaveLength(1);
    });
  });
});
