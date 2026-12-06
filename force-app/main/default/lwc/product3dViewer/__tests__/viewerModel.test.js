// Developed by Aadhar Agarwal
// Jest tests for the viewerModel helpers.

import { parseInstance, computeSlotStack } from "../viewerModel";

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
    },
    {
      stepKey: "Power",
      options: [{ optionCode: "M-PWR", sequence: 1, slotSize: 2 }]
    }
  ]
};

describe("parseInstance", () => {
  it("marks several options of one step selected when RCA reports a line for each", () => {
    const model = parseInstance(viewerConfig, {
      lines: [
        { id: "0QL1", optionCode: "M-CMP-1U" },
        { id: "0QL2", optionCode: "M-CMP-2U" }
      ],
      violations: []
    });

    expect(model.steps[0].options.map((o) => o.selected)).toEqual([true, true]);
    expect(model.steps[0].options.map((o) => o.lineId)).toEqual(["0QL1", "0QL2"]);
  });

  it("marks no option selected when the bridge state has no matching lines", () => {
    const model = parseInstance(viewerConfig, { lines: [], violations: [] });
    expect(model.steps[0].options.every((o) => !o.selected)).toBe(true);
    expect(model.steps[1].options.every((o) => !o.selected)).toBe(true);
  });

  it("marks the option selected whose optionCode matches a bridge line", () => {
    const model = parseInstance(viewerConfig, {
      lines: [{ id: "1", optionCode: "M-CMP-2U" }],
      violations: []
    });
    const compute = model.steps[0];
    expect(compute.options.find((o) => o.optionCode === "M-CMP-2U").selected).toBe(true);
    expect(compute.options.find((o) => o.optionCode === "M-CMP-1U").selected).toBe(false);
  });

  it("ignores a bridge line whose optionCode isn't in the viewer-config catalog", () => {
    const model = parseInstance(viewerConfig, {
      lines: [{ id: "1", optionCode: "SOME-OTHER-PRODUCT" }],
      violations: []
    });
    expect(model.steps.every((step) => step.options.every((o) => !o.selected))).toBe(true);
  });

  it("carries violations and totalAmount through from bridge state", () => {
    const model = parseInstance(viewerConfig, {
      lines: [],
      violations: [{ recordId: "x", message: "Too many.", category: "rules" }],
      totalAmount: 250
    });
    expect(model.violations).toHaveLength(1);
    expect(model.totalAmount).toBe(250);
  });

  it("returns a null frame/mode/empty steps for an empty viewer config", () => {
    const model = parseInstance(undefined, { lines: [] });
    expect(model.frame).toBeNull();
    expect(model.mode).toBeNull();
    expect(model.steps).toEqual([]);
  });
});

describe("computeSlotStack", () => {
  it("stacks selected options, bottom-up, accumulating slot size, and flags them selected", () => {
    const steps = [
      { stepKey: "Compute", options: [{ optionCode: "M-CMP-2U", slotSize: 2, selected: true }] },
      { stepKey: "Power", options: [{ optionCode: "M-PWR", slotSize: 3, selected: true }] }
    ];

    const placements = computeSlotStack(steps);

    expect(placements).toHaveLength(2);
    expect(placements[0]).toMatchObject({
      stepKey: "Compute",
      offsetUnits: 0,
      slotSize: 2,
      selected: true
    });
    expect(placements[1]).toMatchObject({
      stepKey: "Power",
      offsetUnits: 2,
      slotSize: 3,
      selected: true
    });
  });

  it("still returns a placement for a step with nothing selected yet, flagged unselected", () => {
    const steps = [{ stepKey: "Compute", options: [{ optionCode: "X", slotSize: 1, selected: false }] }];

    const placements = computeSlotStack(steps);

    expect(placements).toHaveLength(1);
    expect(placements[0]).toMatchObject({
      stepKey: "Compute",
      selected: false,
      slotSize: 1,
      offsetUnits: 0
    });
  });

  it("sizes an unselected step's placement off its first option", () => {
    const steps = [
      {
        stepKey: "Compute",
        options: [
          { optionCode: "A", slotSize: 4, selected: false },
          { optionCode: "B", slotSize: 1, selected: false }
        ]
      }
    ];

    expect(computeSlotStack(steps)[0]).toMatchObject({ slotSize: 4, option: expect.objectContaining({ optionCode: "A" }) });
  });

  it("returns an empty list for a step with no options at all", () => {
    expect(computeSlotStack([{ stepKey: "Empty", options: [] }])).toEqual([]);
  });

  // An RCA component group may permit several of its components at once.
  it("stacks every selected option of a step, each consuming its own slot height", () => {
    const steps = [
      {
        stepKey: "Compute",
        options: [
          { optionCode: "A", slotSize: 1, selected: true },
          { optionCode: "B", slotSize: 2, selected: true }
        ]
      }
    ];

    expect(computeSlotStack(steps)).toMatchObject([
      { optionCode: "A", selected: true, offsetUnits: 0, slotSize: 1 },
      { optionCode: "B", selected: true, offsetUnits: 1, slotSize: 2 }
    ]);
  });

  it("carries the option code on every placement so a hotspot can name it", () => {
    const steps = [{ stepKey: "Compute", options: [{ optionCode: "A", slotSize: 1, selected: false }] }];
    expect(computeSlotStack(steps)[0].optionCode).toBe("A");
  });
});
