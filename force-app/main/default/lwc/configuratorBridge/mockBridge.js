// Developed by Aadhar Agarwal
// Offline bridge that accepts every selection without calling RCA, for demos with no org.

export function createMockBridge(viewerConfig) {
  // Selected option code -> its step key.
  const stepKeyByOptionCode = new Map();
  let externalChangeCallback;

  // Keyed by AttributeDefinition Id exactly as the real bridge reports them, and seeded with each attribute's first value so a cold demo opens configured.
  const attributeValues = {};
  Object.keys(viewerConfig?.attributes ?? {}).forEach((attributeId) => {
    const first = viewerConfig.attributes[attributeId]?.values?.[0];
    if (first?.value) {
      attributeValues[attributeId] = first.value;
    }
  });

  function currentState() {
    const lines = [];
    stepKeyByOptionCode.forEach((stepKey, optionCode) => {
      lines.push({ id: `mock-${optionCode}`, optionCode, quantity: 1, subtotal: null });
    });
    return {
      lines,
      violations: [],
      totalAmount: null,
      attributeValues: { ...attributeValues },
      // Same shape as RcaBridge; offline the seeded values already are the defaults, so this exists for interface parity.
      attributeDefaults: { ...attributeValues },
      transactionContextId: "mock"
    };
  }

  async function getState() {
    const state = currentState();
    if (typeof externalChangeCallback === "function") {
      externalChangeCallback(state);
    }
    return state;
  }

  async function applySelection(stepKey, optionCode, selected) {
    if (selected) {
      stepKeyByOptionCode.set(optionCode, stepKey);
    } else {
      stepKeyByOptionCode.delete(optionCode);
    }
    const state = currentState();
    if (typeof externalChangeCallback === "function") {
      externalChangeCallback(state);
    }
    return { accepted: true, violations: [], state };
  }

  // Sets an attribute value.
  async function applyAttribute(attributeId, value) {
    if (value === null || value === undefined || value === "") {
      delete attributeValues[attributeId];
    } else {
      attributeValues[attributeId] = value;
    }
    const state = currentState();
    if (typeof externalChangeCallback === "function") {
      externalChangeCallback(state);
    }
    return { accepted: true, violations: [], state };
  }

  function onExternalChange(callback) {
    externalChangeCallback = callback;
  }

  return { getState, applySelection, applyAttribute, onExternalChange };
}
