// Developed by Aadhar Agarwal
// Jest tests for the offline MockBridge.

import { createMockBridge } from "c/configuratorBridge";

const viewerConfig = {
  productFamily: "Sample_Tower",
  mode: "slot",
  frame: { optionCode: "FRAME-TWR", slots: 10 },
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

describe("c-configurator-bridge MockBridge", () => {
  it("starts with no selections", async () => {
    const bridge = createMockBridge(viewerConfig);
    const state = await bridge.getState();
    expect(state.lines).toEqual([]);
    expect(state.violations).toEqual([]);
  });

  it("always accepts a selection and reflects it in state", async () => {
    const bridge = createMockBridge(viewerConfig);
    const result = await bridge.applySelection("Compute", "M-CMP-1U", true);

    expect(result.accepted).toBe(true);
    expect(result.violations).toEqual([]);
    expect(result.state.lines).toEqual([{ id: "mock-M-CMP-1U", optionCode: "M-CMP-1U", quantity: 1, subtotal: null }]);
  });

  // A real component group may allow several components at once, and enforcing its range is RCA's job.
  it("accumulates several selections within one step", async () => {
    const bridge = createMockBridge(viewerConfig);
    await bridge.applySelection("Compute", "M-CMP-1U", true);
    const result = await bridge.applySelection("Compute", "M-CMP-2U", true);

    expect(result.state.lines.map((line) => line.optionCode)).toEqual(["M-CMP-1U", "M-CMP-2U"]);
  });

  it("deselecting one option of a step leaves the other selected", async () => {
    const bridge = createMockBridge(viewerConfig);
    await bridge.applySelection("Compute", "M-CMP-1U", true);
    await bridge.applySelection("Compute", "M-CMP-2U", true);
    const result = await bridge.applySelection("Compute", "M-CMP-1U", false);

    expect(result.state.lines.map((line) => line.optionCode)).toEqual(["M-CMP-2U"]);
  });

  it("deselecting removes the line", async () => {
    const bridge = createMockBridge(viewerConfig);
    await bridge.applySelection("Compute", "M-CMP-1U", true);
    const result = await bridge.applySelection("Compute", "M-CMP-1U", false);

    expect(result.state.lines).toEqual([]);
  });

  it("notifies onExternalChange subscribers on every applySelection", async () => {
    const bridge = createMockBridge(viewerConfig);
    const spy = jest.fn();
    bridge.onExternalChange(spy);

    await bridge.applySelection("Compute", "M-CMP-1U", true);

    expect(spy).toHaveBeenCalledTimes(1);
    expect(spy.mock.calls[0][0].lines[0].optionCode).toBe("M-CMP-1U");
  });
});
