// Developed by Aadhar Agarwal
// Jest tests for the product3dViewer component.

import { createElement } from "lwc";
import Product3dViewer from "c/product3dViewer";
import getViewerConfig from "@salesforce/apex/ProductConfigProvider.getViewerConfig";
import getAddableProductRefs from "@salesforce/apex/ProductConfigProvider.getAddableProductRefs";
import callAction from "@salesforce/apex/ConfiguratorApiService.callAction";

jest.mock("@salesforce/apex/ProductConfigProvider.getViewerConfig", () => ({ default: jest.fn() }), { virtual: true });
jest.mock("@salesforce/apex/ProductConfigProvider.getAddableProductRefs", () => ({ default: jest.fn() }), { virtual: true });
jest.mock("@salesforce/apex/ConfiguratorApiService.callAction", () => ({ default: jest.fn() }), { virtual: true });

// Captures the component's channel subscriber so tests can deliver a message the way RCA does.
let channelSubscriber;
jest.mock(
  "lightning/messageService",
  () => ({
    publish: jest.fn(),
    subscribe: jest.fn((_context, _channel, handler) => {
      channelSubscriber = handler;
      return { id: "sub" };
    }),
    unsubscribe: jest.fn(() => {
      channelSubscriber = null;
    }),
    MessageContext: {}
  }),
  { virtual: true }
);

function publishToChannel(message) {
  if (!channelSubscriber) {
    throw new Error("component did not subscribe to the configurator channel");
  }
  channelSubscriber(message);
}

// Routes the single Apex transport by action name.
function mockConfiguratorApi({ lines = [] } = {}) {
  callAction.mockImplementation(({ action }) => {
    if (action === "load-instance") {
      return Promise.resolve(JSON.stringify({ contextId: "ctx-1", success: true, errors: [] }));
    }
    if (action === "configure") {
      return Promise.resolve(
        JSON.stringify({
          transactionContext: { SalesTransaction: [{ SalesTransactionItem: lines }] },
          messages: {},
          success: true,
          errors: []
        })
      );
    }
    return Promise.resolve(JSON.stringify({ success: true, errors: [], configuratorMessages: {} }));
  });
}

const readCallCount = () => callAction.mock.calls.filter(([arg]) => arg.action === "configure").length;

const SAMPLE_VIEWER_CONFIG = {
  productFamily: "Sample_Tower",
  mode: "slot",
  frame: { optionCode: "FRAME-TWR", assetUrl: "/resource/frame.glb", slots: 10 },
  steps: [
    {
      stepKey: "Compute",
      options: [
        { optionCode: "M-CMP-1U", sequence: 1, slotSize: 1 },
        { optionCode: "M-CMP-2U", sequence: 2, slotSize: 2 }
      ]
    }
  ]
};

class FakeObject3D {
  constructor() {
    this.children = [];
    this.userData = {};
    this.position = { set: jest.fn() };
  }
  add(child) {
    this.children.push(child);
  }
  remove(child) {
    this.children = this.children.filter((c) => c !== child);
  }
  getObjectByName() {
    return null;
  }
  traverse(callback) {
    callback(this);
    this.children.forEach((child) => child.traverse(callback));
  }
  // Hotspot pills project this to screen space every frame.
  getWorldPosition(target) {
    return target.set(0, 0, 0);
  }
}

function installFakeThree() {
  window.THREE = {
    Scene: class extends FakeObject3D {},
    Group: class extends FakeObject3D {},
    Color: class {},
    Vector3: class {
      constructor(x = 0, y = 0, z = 0) {
        this.set(x, y, z);
      }
      set(x, y, z) {
        this.x = x;
        this.y = y;
        this.z = z;
        return this;
      }
      project() {
        return this;
      }
      subVectors() {
        return this;
      }
      length() {
        return 0;
      }
      divideScalar() {
        return this;
      }
      equals() {
        return true;
      }
      copy(other) {
        return this.set(other.x, other.y, other.z);
      }
      clone() {
        return new window.THREE.Vector3(this.x, this.y, this.z);
      }
      dot() {
        return 1;
      }
    },
    Quaternion: class {
      equals() {
        return true;
      }
    },
    Box3: class {
      isEmpty() {
        return true;
      }
      expandByObject() {
        return this;
      }
      expandByScalar() {
        return this;
      }
      containsPoint() {
        return false;
      }
      setFromObject() {
        return this;
      }
      clone() {
        return this;
      }
      clampPoint(point, target) {
        return target.copy(point);
      }
    },
    Raycaster: class {
      set() {}
      intersectObjects() {
        return [];
      }
    },
    PerspectiveCamera: class {
      constructor() {
        this.position = { set: jest.fn() };
      }
      updateProjectionMatrix() {}
      getWorldPosition(target) {
        return target;
      }
      getWorldQuaternion(target) {
        return target;
      }
    },
    WebGLRenderer: class {
      constructor() {
        this.domElement = document.createElement("canvas");
      }
      setSize() {}
      setPixelRatio() {}
      render() {}
      dispose() {}
    },
    AmbientLight: class {},
    DirectionalLight: class {
      constructor() {
        this.position = { set: jest.fn() };
      }
    },
    OrbitControls: class {
      update() {}
      dispose() {}
    },
    BoxGeometry: class {},
    MeshStandardMaterial: class {
      constructor() {
        this.userData = {};
      }
    },
    Mesh: class extends FakeObject3D {
      constructor(geometry, material) {
        super();
        this.isMesh = true;
        this.geometry = geometry;
        this.material = material;
      }
    },
    GLTFLoader: class {
      load(url, onLoad) {
        onLoad({ scene: new FakeObject3D() });
      }
    }
  };
}

function flushPromises() {
  // eslint-disable-next-line @lwc/lwc/no-async-operation
  return new Promise((resolve) => setTimeout(resolve, 0));
}

describe("c-product3d-viewer", () => {
  beforeEach(() => {
    installFakeThree();
    global.ResizeObserver = class {
      observe() {}
      disconnect() {}
    };
    jest.spyOn(window, "requestAnimationFrame").mockReturnValue(1);
    jest.spyOn(window, "cancelAnimationFrame").mockImplementation(() => {});
    getViewerConfig.mockReset();
    callAction.mockReset();
    // RcaBridge prefetches the option catalog to correlate response lines by Product Id.
    getAddableProductRefs.mockReset();
    getAddableProductRefs.mockResolvedValue({});
  });

  afterEach(() => {
    while (document.body.firstChild) {
      document.body.removeChild(document.body.firstChild);
    }
    delete window.THREE;
    jest.restoreAllMocks();
  });

  it("shows an error when the product family has no configurator metadata", async () => {
    getViewerConfig.mockResolvedValue(JSON.stringify({ productFamily: "Unknown", mode: null, frame: null, steps: [] }));

    const element = createElement("c-product3d-viewer", { is: Product3dViewer });
    element.productFamily = "Unknown";
    document.body.appendChild(element);
    await flushPromises();
    await flushPromises();

    const alert = element.shadowRoot.querySelector('[role="alert"]');
    expect(alert.textContent).toContain("No configurator metadata found");
  });

  it("shows an error when getViewerConfig fails", async () => {
    getViewerConfig.mockRejectedValue(new Error("boom"));

    const element = createElement("c-product3d-viewer", { is: Product3dViewer });
    element.productFamily = "Sample_Tower";
    document.body.appendChild(element);
    await flushPromises();
    await flushPromises();

    const alert = element.shadowRoot.querySelector('[role="alert"]');
    expect(alert.textContent).toContain("Failed to load product configuration");
  });

  it("never schedules background polling", async () => {
    getViewerConfig.mockResolvedValue(JSON.stringify(SAMPLE_VIEWER_CONFIG));
    mockConfiguratorApi();
    const setIntervalSpy = jest.spyOn(window, "setInterval");

    const element = createElement("c-product3d-viewer", { is: Product3dViewer });
    element.productFamily = "Sample_Tower";
    element.transactionId = "0Q0xxx";
    document.body.appendChild(element);
    await flushPromises();
    await flushPromises();
    await flushPromises();

    expect(setIntervalSpy).not.toHaveBeenCalled();
    // Exactly one read: the initial load.
    expect(readCallCount()).toBe(1);
  });

  it("never mutates the transaction as a side effect of rendering its option list", async () => {
    // The component renders its own checkboxes but is still not an owner of option state.
    getViewerConfig.mockResolvedValue(JSON.stringify(SAMPLE_VIEWER_CONFIG));
    getAddableProductRefs.mockResolvedValue({
      "M-CMP-2U": { productId: "01tCMP2", pricebookEntryId: "01u", productSellingModelId: "0jP" }
    });
    mockConfiguratorApi({ lines: [{ id: "ref_x", Product: "01tCMP2", ProductCode: null }] });

    const element = createElement("c-product3d-viewer", { is: Product3dViewer });
    element.productFamily = "Sample_Tower";
    element.transactionId = "0Q0xxx";
    document.body.appendChild(element);
    await flushPromises();
    await flushPromises();
    await flushPromises();

    const actions = callAction.mock.calls.map(([a]) => a.action);
    expect(actions).not.toContain("add-nodes");
    expect(actions).not.toContain("save-instance");
  });

  describe("configurator message channel", () => {
    // The shape RCA publishes: { action: "valueChanged", data: [{ key, field: "AttributeField", attributeId, value }] }.
    const CONFIG_WITH_ATTRIBUTES = {
      ...SAMPLE_VIEWER_CONFIG,
      attributes: {
        "0tjCOLOR": {
          attributeId: "0tjCOLOR",
          attributeCode: "CHASSIS_COLOR",
          label: "Chassis Color",
          valueStyles: {
            Graphite: { colorHex: "#3A3A3C" },
            "Arctic White": { colorHex: "#E8E9EB" }
          }
        }
      }
    };

    async function mountWithAttributes() {
      getViewerConfig.mockResolvedValue(JSON.stringify(CONFIG_WITH_ATTRIBUTES));
      mockConfiguratorApi();
      const element = createElement("c-product3d-viewer", { is: Product3dViewer });
      element.productFamily = "Sample_Tower";
      element.transactionId = "0Q0xxx";
      document.body.appendChild(element);
      await flushPromises();
      await flushPromises();
      await flushPromises();
      return element;
    }

    const valueChanged = (attributeId, value) => ({
      action: "valueChanged",
      data: [{ key: ["0QL1"], field: "AttributeField", attributeId, value }]
    });

    it("accepts an attribute value published by RCA's own panel without erroring", async () => {
      // The viewer renders no diagnostic summary.
      const element = await mountWithAttributes();
      publishToChannel(valueChanged("0tjCOLOR", "Arctic White"));
      await flushPromises();

      expect(element.shadowRoot.querySelector('[role="alert"]')).toBeNull();
    });

    it("ignores messages that are not attribute changes rather than throwing", async () => {
      await mountWithAttributes();
      expect(() => {
        publishToChannel({ action: "somethingElse" });
        publishToChannel({ action: "valueChanged" });
        publishToChannel({
          action: "valueChanged",
          data: [{ key: ["0QL1"], field: "SomeOtherField", value: "x" }]
        });
      }).not.toThrow();
    });

    it("does not treat a channel message as a reason to mutate the transaction", async () => {
      await mountWithAttributes();
      callAction.mockClear();
      publishToChannel(valueChanged("0tjCOLOR", "Jet Black"));
      await flushPromises();

      expect(callAction).not.toHaveBeenCalled();
    });
  });

  describe("hotspot pills", () => {
    // A `configure` read carrying the bundle's catalog, whose productRelatedComponent.id is the only source for the id a select message must name.
    const CATALOG = {
      catalogProducts: [
        {
          id: "01tFRAME",
          productComponentGroups: [
            {
              code: "Compute",
              components: [
                {
                  productCode: "M-CMP-1U",
                  id: "01tCMP1",
                  productRelatedComponent: { id: "0dSCMP1" }
                },
                {
                  productCode: "M-CMP-2U",
                  id: "01tCMP2",
                  productRelatedComponent: { id: "0dSCMP2" }
                }
              ]
            }
          ]
        }
      ]
    };

    const CONFIG_WITH_LABELS = {
      ...SAMPLE_VIEWER_CONFIG,
      steps: [
        {
          stepKey: "Compute",
          options: [
            { optionCode: "M-CMP-1U", label: "Compute Node 1U", sequence: 1, slotSize: 1 },
            { optionCode: "M-CMP-2U", label: "Compute Node 2U", sequence: 2, slotSize: 2 }
          ]
        }
      ]
    };

    // The configured bundle's own line.
    const ROOT_LINE = {
      id: "0QLROOT",
      Product: "01tFRAME",
      ProductCode: "FRAME-TWR",
      LineItemPath: "0QLROOT"
    };

    async function mountWithCatalog({ lines = [] } = {}) {
      getViewerConfig.mockResolvedValue(JSON.stringify(CONFIG_WITH_LABELS));
      callAction.mockImplementation(({ action }) => {
        if (action === "configure") {
          return Promise.resolve(
            JSON.stringify({
              ...CATALOG,
              transactionContext: {
                SalesTransaction: [{ SalesTransactionItem: [ROOT_LINE, ...lines] }]
              },
              messages: {},
              success: true,
              errors: []
            })
          );
        }
        return Promise.resolve(JSON.stringify({ success: true, errors: [] }));
      });
      const element = createElement("c-product3d-viewer", { is: Product3dViewer });
      element.productFamily = "Sample_Tower";
      element.transactionId = "0Q0xxx";
      element.transactionLineId = "0QLROOT";
      document.body.appendChild(element);
      await flushPromises();
      await flushPromises();
      await flushPromises();
      return element;
    }

    const pills = (element) => Array.from(element.shadowRoot.querySelectorAll(".hotspot-layer button"));

    it("labels each pill from authored metadata, not from the option code", async () => {
      const element = await mountWithCatalog();
      expect(pills(element).map((pill) => pill.textContent)).toContain("Compute Node 1U");
    });

    it("colours a pill green once RCA reports the component as selected", async () => {
      const element = await mountWithCatalog({
        lines: [
          {
            id: "0QLCMP1",
            Product: "01tCMP1",
            ProductCode: "M-CMP-1U",
            LineItemPath: "0QLROOT/0QLCMP1"
          }
        ]
      });

      const pill = pills(element).find((p) => p.textContent === "Compute Node 1U");
      expect(pill.className).toContain("hotspot_selected");
      expect(pill.getAttribute("aria-pressed")).toBe("true");
    });

    it("publishes a select on the configurator channel when an available pill is clicked", async () => {
      const { publish } = require("lightning/messageService");
      const element = await mountWithCatalog();
      publish.mockClear();

      pills(element)
        .find((p) => p.textContent === "Compute Node 1U")
        .click();

      expect(publish).toHaveBeenCalledTimes(1);
      const [, , message] = publish.mock.calls[0];
      expect(message).toEqual({
        action: "valueChanged",
        data: [{ field: "isSelected", productRelatedComponentId: "0dSCMP1", value: true }]
      });
    });

    it("publishes a deselect carrying the line key when a selected pill is clicked", async () => {
      const { publish } = require("lightning/messageService");
      const element = await mountWithCatalog({
        lines: [
          {
            id: "0QLCMP1",
            Product: "01tCMP1",
            ProductCode: "M-CMP-1U",
            LineItemPath: "0QLROOT/0QLCMP1"
          }
        ]
      });
      publish.mockClear();

      pills(element)
        .find((p) => p.textContent === "Compute Node 1U")
        .click();

      const [, , message] = publish.mock.calls[0];
      // Without `key`, or with a stale one, the native Data Manager hangs on "Processing…".
      expect(message.data[0]).toEqual({
        field: "isSelected",
        productRelatedComponentId: "0dSCMP1",
        value: false,
        key: ["0QLROOT", "0QLCMP1"]
      });
    });

    it("never writes to the database from a pill click", async () => {
      const element = await mountWithCatalog();
      callAction.mockClear();

      pills(element)
        .find((p) => p.textContent === "Compute Node 1U")
        .click();
      await flushPromises();

      expect(callAction).not.toHaveBeenCalled();
    });
  });
});
