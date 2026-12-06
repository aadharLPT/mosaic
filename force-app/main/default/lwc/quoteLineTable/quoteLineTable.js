// Developed by Aadhar Agarwal
// Document Builder section showing the quote lines and totals.

import { LightningElement, api, wire } from "lwc";
import getQuoteSummary from "@salesforce/apex/QuoteDocumentController.getQuoteSummary";
import { formatCurrency, formatQuantity, formatPercent } from "c/quoteDocumentFormat";

export default class QuoteLineTable extends LightningElement {
  @api recordId;
  @api objectApiName;

  // Exposed so a template author can retitle the block without a code change.
  @api heading = "Quote summary";

  summary;

  @wire(getQuoteSummary, { quoteId: "$recordId" })
  wiredSummary({ data }) {
    if (data) {
      this.summary = data;
    }
  }

  get hasRows() {
    return !!this.summary && this.summary.lines && this.summary.lines.length > 0;
  }

  get showDiscountColumn() {
    return !!this.summary && this.summary.showDiscountColumn;
  }

  get rows() {
    if (!this.hasRows) {
      return [];
    }
    const code = this.summary.currencyCode;
    // Striping is computed here rather than with :nth-child, which a PDF converter can ignore silently.
    let stripe = false;
    return this.summary.lines.map((line, index) => {
      if (!line.isComponent) {
        stripe = false;
      } else {
        stripe = !stripe;
      }
      const rowClass = line.isComponent ? `qt-row qt-row-child${stripe ? " qt-row-alt" : ""}` : "qt-row qt-row-parent";
      return {
        key: `${index}-${line.productCode || line.productName}`,
        productName: line.productName,
        productCode: line.productCode,
        quantity: formatQuantity(line.quantity),
        unitPrice: formatCurrency(line.unitPrice, code),
        discount: formatPercent(line.discountPercent),
        lineTotal: formatCurrency(line.lineTotal, code),
        rowClass,
        nameClass: line.isComponent ? "qt-td qt-name qt-name-child" : "qt-td qt-name qt-name-parent",
        cellClass: line.isComponent ? "qt-td qt-num qt-child" : "qt-td qt-num"
      };
    });
  }

  // The standard breakdown, always in full with nulls rendered as zero.
  get totalRows() {
    if (!this.summary) {
      return [];
    }
    const code = this.summary.currencyCode;
    const money = (value) => formatCurrency(value === null || value === undefined ? 0 : value, code);
    return [
      { key: "subtotal", label: "Subtotal", value: money(this.summary.subtotal) },
      { key: "discount", label: "Discount", value: money(this.summary.discountAmount) },
      { key: "tax", label: "Tax", value: money(this.summary.tax) },
      { key: "shipping", label: "Shipping and handling", value: money(this.summary.shipping) }
    ];
  }

  get lineCountLabel() {
    const count = this.hasRows ? this.summary.lines.length : 0;
    return count === 1 ? "1 item" : `${count} items`;
  }

  get grandTotal() {
    return this.summary ? formatCurrency(this.summary.grandTotal, this.summary.currencyCode) : "";
  }
}
