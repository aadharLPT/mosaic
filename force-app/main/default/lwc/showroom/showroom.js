// Developed by Aadhar Agarwal
// Customer-facing Virtual Showroom page with the 3D model, order summary, passcode gate and e-signature.

import { LightningElement, track } from "lwc";
import getShowroom from "@salesforce/apex/ShowroomController.getShowroom";
import requestPasscode from "@salesforce/apex/ShowroomController.requestPasscode";
import verifyPasscode from "@salesforce/apex/ShowroomController.verifyPasscode";
import submitSignature from "@salesforce/apex/ShowroomController.submitSignature";

// Where a verified session is remembered, keyed per link.
const GRANT_KEY_PREFIX = "showroom-grant-";
const CODE_LENGTH = 6;

export default class Showroom extends LightningElement {
  @track view;
  loading = true;
  loadError;

  // Passcode state.
  code = "";
  codeSent = false;
  otpMessage;
  otpError;
  otpBusy = false;

  token = "";

  connectedCallback() {
    this.token = this.tokenFromUrl();
    this.load();
  }

  async load() {
    try {
      this.view = await getShowroom({
        token: this.token,
        grant: this.readGrant()
      });
      // A grant the server no longer accepts is removed so it is not resent on every load.
      if (this.view?.otpChallenge) {
        this.clearGrant();
      }
    } catch {
      // A guest must not see an Apex stack trace; the console keeps the detail for us.
      this.loadError = "We couldn't open this page. Please contact your sales representative.";
    } finally {
      this.loading = false;
    }
  }

  tokenFromUrl() {
    try {
      return new URLSearchParams(window.location.search).get("t") ?? "";
    } catch {
      return "";
    }
  }

  // Storage access throws outright in some privacy modes.
  get grantKey() {
    return `${GRANT_KEY_PREFIX}${this.token}`;
  }

  readGrant() {
    try {
      return window.sessionStorage.getItem(this.grantKey) ?? "";
    } catch {
      return "";
    }
  }

  storeGrant(grant) {
    try {
      window.sessionStorage.setItem(this.grantKey, grant);
    } catch {
      // Non-fatal: the page still works for this load, the customer is challenged again next time.
    }
  }

  clearGrant() {
    try {
      window.sessionStorage.removeItem(this.grantKey);
    } catch {
      // Nothing to do - a grant we cannot remove is one the server will reject anyway.
    }
  }

  // Passcode gate

  get otpChallenge() {
    return !this.loading && !this.loadError && this.view?.otpChallenge === true;
  }

  get otpHint() {
    return this.view?.otpHint;
  }

  get codeIncomplete() {
    return this.code.length !== CODE_LENGTH;
  }

  get verifyDisabled() {
    return this.otpBusy || this.codeIncomplete;
  }

  get sendLabel() {
    if (this.otpBusy && !this.codeSent) {
      return "Sending…";
    }
    return this.codeSent ? "Send a new code" : "Email me a code";
  }

  handleCodeChange(event) {
    // Digits only, capped at the code length.
    this.code = (event.target.value ?? "").replace(/\D/g, "").slice(0, CODE_LENGTH);
    this.otpError = undefined;
  }

  async handleSendCode() {
    this.otpBusy = true;
    this.otpError = undefined;
    this.otpMessage = undefined;
    try {
      const outcome = await requestPasscode({ token: this.token });
      if (outcome.sent) {
        this.codeSent = true;
        this.otpMessage = outcome.message;
        this.code = "";
      } else {
        this.otpError = outcome.message;
      }
    } catch {
      this.otpError = "We couldn't send a code just now. Please try again.";
    } finally {
      this.otpBusy = false;
    }
  }

  async handleVerify() {
    this.otpBusy = true;
    this.otpError = undefined;
    try {
      const result = await verifyPasscode({ token: this.token, code: this.code });
      if (result.verified) {
        this.storeGrant(result.grant);
        // The server returns the unlocked page with the verdict.
        this.view = result.view;
        this.otpMessage = undefined;
      } else {
        this.otpError = result.message;
      }
    } catch {
      this.otpError = "We couldn't check that code. Please try again.";
    } finally {
      // Cleared on success and failure alike.
      this.code = "";
      this.otpBusy = false;
    }
  }

  // Accept & sign

  signerName = "";
  signerEmail = "";
  agreed = false;
  hasSignature = false;
  signing = false;
  signError;
  // Set locally the moment the server accepts, so the page confirms without another round trip.
  justSigned = false;

  get showSignSection() {
    return this.ready && !this.signed;
  }

  // Signed either before this visit or during it.
  get signed() {
    return this.justSigned || this.view?.alreadySigned === true;
  }

  get signedMessage() {
    if (this.justSigned) {
      return "Thank you. Your acceptance has been recorded.";
    }
    const who = this.view?.signerName;
    const when = this.view?.signedAt
      ? new Date(this.view.signedAt).toLocaleDateString(undefined, {
          year: "numeric",
          month: "long",
          day: "numeric"
        })
      : null;
    if (who && when) {
      return `Accepted by ${who} on ${when}.`;
    }
    return "This quote has been accepted.";
  }

  // The quote has been edited since this customer accepted it.
  get configurationChanged() {
    return this.view?.configurationChanged === true && !this.justSigned;
  }

  get signedDateLabel() {
    if (!this.view?.signedAt) {
      return "the date you accepted";
    }
    return new Date(this.view.signedAt).toLocaleDateString(undefined, {
      year: "numeric",
      month: "long",
      day: "numeric"
    });
  }

  get signDisabled() {
    return this.signing || !this.signerName.trim() || !this.signerEmail.trim() || !this.agreed || !this.hasSignature;
  }

  handleSignerName(event) {
    this.signerName = event.target.value ?? "";
    this.signError = undefined;
  }

  handleSignerEmail(event) {
    this.signerEmail = event.target.value ?? "";
    this.signError = undefined;
  }

  handleAgreedChange(event) {
    this.agreed = event.target.checked;
    this.signError = undefined;
  }

  handleSignatureChange(event) {
    this.hasSignature = event.detail.hasMark;
    this.signError = undefined;
  }

  async handleSign() {
    const pad = this.template.querySelector("c-signature-pad");
    const signatureImage = pad?.signatureImage;
    if (!signatureImage) {
      this.signError = "Please draw your signature.";
      return;
    }

    this.signing = true;
    this.signError = undefined;
    try {
      const result = await submitSignature({
        token: this.token,
        grant: this.readGrant(),
        signerName: this.signerName,
        signerEmail: this.signerEmail,
        agreed: this.agreed,
        signatureImage
      });
      if (result.accepted) {
        this.justSigned = true;
      } else {
        this.signError = result.message;
      }
    } catch {
      this.signError = "We couldn't record your acceptance. Please try again.";
    } finally {
      this.signing = false;
    }
  }

  // Page

  get ready() {
    return !this.loading && !this.loadError && this.view?.valid === true;
  }

  // Any reason the page cannot be shown.
  get unavailableMessage() {
    if (this.loadError) {
      return this.loadError;
    }
    if (this.loading || this.view?.valid || this.view?.otpChallenge) {
      return null;
    }
    if (this.isNotConfigured) {
      return "Your sales contact hasn't finished building the product on this quote yet.";
    }
    if (this.unavailableCode === "EXPIRED") {
      return "Showroom links are set to stop working after a while, and this one has passed its date.";
    }
    return this.view?.unavailableReason;
  }

  // The server's reason as a code.
  get unavailableCode() {
    return this.view?.unavailableCode;
  }

  // The one case that is not a dead end.
  get isNotConfigured() {
    return !this.loadError && this.unavailableCode === "NOT_CONFIGURED";
  }

  get unavailableTitle() {
    if (this.loadError) {
      return "We couldn't open this page";
    }
    if (this.isNotConfigured) {
      return "Nothing to show just yet";
    }
    if (this.unavailableCode === "EXPIRED") {
      return "This link has expired";
    }
    return "This link is closed";
  }

  // What to do about it.
  get unavailableHint() {
    if (this.isNotConfigured) {
      return "Keep this link - it will show your configuration as soon as it's ready. Nothing here needs to change.";
    }
    return "Ask your sales contact to send you a new link and you'll be able to view your configuration again.";
  }

  get preparedForLabel() {
    return this.view?.accountName ? `Prepared for ${this.view.accountName}` : null;
  }

  get products() {
    return this.view?.products ?? [];
  }

  // The page is titled by the product only when there is exactly one to name.
  get headerTitle() {
    const products = this.products;
    return products.length === 1 ? products[0].productName : this.view?.quoteNumber ? `Quote ${this.view.quoteNumber}` : "Your configuration";
  }

  get configuredSectionTitle() {
    return this.products.length > 1 ? "Your configured products" : "Your configured product";
  }

  // One block per configured bundle.
  get productBlocks() {
    const products = this.products;
    const totalPerName = products.reduce((counts, product) => {
      counts[product.productName] = (counts[product.productName] ?? 0) + 1;
      return counts;
    }, {});
    const seenPerName = {};

    return products.map((product, index) => {
      const total = totalPerName[product.productName] ?? 1;
      const position = (seenPerName[product.productName] = (seenPerName[product.productName] ?? 0) + 1);
      const highlights = product.highlights ?? [];
      return {
        key: `${index}-${product.productCode ?? product.productName}`,
        productName: product.productName,
        productCode: product.productCode,
        viewerConfigJson: product.viewerConfigJson,
        configurationPayload: product.configurationPayload,
        hasHighlights: highlights.length > 0,
        // Chips need a stable key, and the same label can legitimately appear twice.
        chips: highlights.map((label, chipIndex) => ({
          key: `${index}-${chipIndex}-${label}`,
          label
        })),
        showCounter: total > 1,
        counterLabel: `${position} of ${total}`
      };
    });
  }

  // Rows carry their own key and class so the template stays free of logic.
  get lineRows() {
    return (this.view?.lines ?? []).map((line, index) => ({
      key: `${index}-${line.name}`,
      name: line.name,
      quantity: line.quantity,
      unitPrice: line.unitPrice,
      lineTotal: line.lineTotal,
      rowClass: line.isBundle ? "showroom__row showroom__row_bundle" : "showroom__row"
    }));
  }

  get expiryLabel() {
    if (!this.view?.expiresAt) {
      return null;
    }
    return new Date(this.view.expiresAt).toLocaleDateString(undefined, {
      year: "numeric",
      month: "long",
      day: "numeric"
    });
  }
}
