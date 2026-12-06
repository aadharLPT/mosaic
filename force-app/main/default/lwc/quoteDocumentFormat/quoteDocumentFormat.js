// Developed by Aadhar Agarwal
// Shared money, quantity and percent formatting for the Document Builder sections.

export function formatCurrency(value, currencyCode) {
  if (value === null || value === undefined || value === "") {
    return "";
  }
  const amount = Number(value);
  if (Number.isNaN(amount)) {
    return "";
  }
  try {
    return new Intl.NumberFormat(undefined, {
      style: "currency",
      currency: currencyCode || "USD",
      minimumFractionDigits: 2,
      maximumFractionDigits: 2
    }).format(amount);
  } catch {
    return amount.toFixed(2);
  }
}

// Quantities print as integers when whole, since "1" reads better than "1.00" in a line table.
export function formatQuantity(value) {
  if (value === null || value === undefined) {
    return "";
  }
  const quantity = Number(value);
  if (Number.isNaN(quantity)) {
    return "";
  }
  return Number.isInteger(quantity) ? String(quantity) : String(quantity);
}

// Blank rather than "0%" when there is no discount, so the column stays quiet.
export function formatPercent(value) {
  if (value === null || value === undefined || Number(value) === 0) {
    return "";
  }
  const percent = Number(value);
  return Number.isNaN(percent) ? "" : `${percent}%`;
}
