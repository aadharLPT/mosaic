// Developed by Aadhar Agarwal
// Document Builder section showing the 3D drawing and chosen options of each configured bundle.

import { LightningElement, api, wire } from "lwc";
import getConfiguredBuilds from "@salesforce/apex/QuoteDocumentController.getConfiguredBuilds";

export default class QuoteConfigurationSection extends LightningElement {
  @api recordId;
  @api objectApiName;

  // Section heading.
  @api heading = "Configured build";

  builds = [];
  loadFailed = false;

  @wire(getConfiguredBuilds, { quoteId: "$recordId" })
  wiredBuilds({ data, error }) {
    if (data) {
      this.builds = data.map(decorate);
      this.loadFailed = false;
    } else if (error) {
      this.builds = [];
      this.loadFailed = true;
    }
  }

  get hasBuilds() {
    return this.builds.length > 0;
  }
}

// Precomputes what the template cannot express, and gives every repeated node a stable key.
function decorate(build, index) {
  const items = build.items || [];
  // Striping is computed here rather than with :nth-child, which a PDF converter can ignore silently.
  let stripe = false;
  return {
    key: `${build.productCode || "build"}-${index}`,
    productName: build.productName,
    productCode: build.productCode,
    caption: build.caption,
    hasCaption: !!build.caption,
    imageUrl: build.imageUrl,
    hasImage: !!build.hasImage,
    items: items.map((item, i) => {
      if (!item.isBase) {
        stripe = !stripe;
      }
      return decorateItem(item, i, stripe);
    }),
    hasItems: items.length > 0
  };
}

function decorateItem(item, index, stripe) {
  const details = item.details || [];
  let rowClass = "cfg-row";
  if (item.isBase) {
    rowClass += " cfg-row-base";
  } else if (stripe) {
    rowClass += " cfg-row-alt";
  }
  return {
    key: `${item.code || item.name || "item"}-${index}`,
    name: item.name,
    isBase: !!item.isBase,
    rowClass,
    details: details.map((row, i) => ({ ...row, key: `d-${index}-${i}-${row.label}` })),
    hasDetail: details.length > 0
  };
}
