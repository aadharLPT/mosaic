// Developed by Aadhar Agarwal
// Pure view-model helpers that turn a bridge state into selections and slot placements.

export function parseInstance(viewerConfig, bridgeState) {
  const lines = bridgeState?.lines ?? [];
  const knownOptionCodes = new Set();
  (viewerConfig?.steps ?? []).forEach((step) => {
    step.options.forEach((option) => knownOptionCodes.add(option.optionCode));
  });

  // Selection is tracked per option, not per step, because a component group can allow several of its components at once.
  const selectedOptionCodes = new Set();
  // The quote line behind each selected option.
  const lineIdByOptionCode = new Map();
  lines.forEach((line) => {
    if (!knownOptionCodes.has(line.optionCode)) {
      return;
    }
    selectedOptionCodes.add(line.optionCode);
    lineIdByOptionCode.set(line.optionCode, line.id ?? null);
  });

  const steps = (viewerConfig?.steps ?? []).map((step) => ({
    stepKey: step.stepKey,
    options: step.options.map((option) => {
      const selected = selectedOptionCodes.has(option.optionCode);
      return {
        ...option,
        selected,
        lineId: selected ? (lineIdByOptionCode.get(option.optionCode) ?? null) : null
      };
    })
  }));

  return {
    productFamily: viewerConfig?.productFamily ?? null,
    mode: viewerConfig?.mode ?? null,
    frame: viewerConfig?.frame ?? null,
    steps,
    violations: bridgeState?.violations ?? [],
    totalAmount: bridgeState?.totalAmount ?? null
  };
}

// Bottom-up cumulative Y placement in slot units, in step order.
export function computeSlotStack(steps) {
  let cumulativeUnits = 0;
  const placements = [];
  (steps ?? []).forEach((step) => {
    const selected = (step.options ?? []).filter((option) => option.selected);
    // Nothing chosen in this group yet: one placeholder standing in for the whole group.
    const entries = selected.length > 0 ? selected : (step.options ?? []).slice(0, 1);
    entries.forEach((option) => {
      const slotSize = option.slotSize ?? 1;
      placements.push({
        stepKey: step.stepKey,
        optionCode: option.optionCode,
        option,
        selected: !!option.selected,
        offsetUnits: cumulativeUnits,
        slotSize
      });
      cumulativeUnits += slotSize;
    });
  });
  return placements;
}
