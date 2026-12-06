// Developed by Aadhar Agarwal
// Document Builder section showing the captured showroom signature or blank signing lines.

import { LightningElement, api, wire } from "lwc";
import getSignature from "@salesforce/apex/QuoteDocumentController.getSignature";

export default class QuoteSignatureBlock extends LightningElement {
  @api recordId;
  @api objectApiName;

  // Exposed so a template author can retitle the block without a code change.
  @api heading = "Acceptance";

  signature;

  @wire(getSignature, { quoteId: "$recordId" })
  wiredSignature({ data }) {
    if (data) {
      this.signature = data;
    }
  }

  get isSigned() {
    return !!this.signature && this.signature.signed;
  }

  // Blank signing lines are the default, including while the wire is outstanding.
  get isUnsigned() {
    return !this.isSigned;
  }

  get hasSignatureImage() {
    return this.isSigned && this.signature.hasSignatureImage;
  }

  get signerName() {
    return this.signature ? this.signature.signerName : "";
  }

  get signerEmail() {
    return this.signature ? this.signature.signerEmail : "";
  }

  get signedAt() {
    return this.signature ? this.signature.signedAt : "";
  }

  get signatureImageUrl() {
    return this.signature ? this.signature.signatureImageUrl : "";
  }
}
