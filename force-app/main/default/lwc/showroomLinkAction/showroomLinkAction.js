// Developed by Aadhar Agarwal
// Quote quick action panel where the rep creates, copies and revokes Virtual Showroom links.

import { LightningElement, api } from "lwc";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import generateLink from "@salesforce/apex/ShowroomLinkGenerator.generateLink";
import listLinks from "@salesforce/apex/ShowroomLinkGenerator.listLinks";
import revokeLink from "@salesforce/apex/ShowroomLinkGenerator.revokeLink";
import deleteLink from "@salesforce/apex/ShowroomLinkGenerator.deleteLink";
import getExistingLink from "@salesforce/apex/ShowroomLinkGenerator.getExistingLink";
import fileSignature from "@salesforce/apex/ShowroomLinkGenerator.fileSignature";

// The modal is short.
const VISIBLE_LINKS = 5;
// Long enough to read "Copied", short enough that a second copy is never blocked.
const COPIED_RESET_MS = 2500;

// What a link actually enforces, in the rep's words.
function describeProtection(link) {
  if (!link.otpRequired) {
    return "Anyone with the link";
  }
  return link.recipientEmail ? `Passcode sent to ${link.recipientEmail}` : "Passcode required";
}

export default class ShowroomLinkAction extends LightningElement {
  // Loading is driven by the setter.
  @api
  get recordId() {
    return this.quoteId;
  }
  set recordId(value) {
    this.quoteId = value;
    if (value) {
      this.load();
    }
  }

  quoteId;

  url;
  expiresAt;
  linkOtpRequired = false;
  linkRecipient;

  errorMessage;
  working = false;
  copied = false;

  // Options for the NEXT link minted; they never alter one that already exists.
  otpRequired = false;
  recipientEmail = "";
  // Only offered once the quote has been accepted - see the warning in the template.
  requireNewAcceptance = false;

  links = [];
  revokingId;

  // True until the opening lookup finishes, so the panel does not flash its empty state first.
  loading = true;
  // The "create a different link" disclosure, closed by default - it is the rarer intent.
  showOptions = false;
  // Set once this session has minted a link, and never cleared.
  justGenerated = false;

  // Shows the quote's existing link immediately on open, since the common intent is "give me the link to send".
  async load() {
    try {
      const [current] = await Promise.all([getExistingLink({ quoteId: this.quoteId }), this.refreshLinks()]);
      if (current) {
        this.applyLink(current);
      }
    } catch (e) {
      // Surfaced rather than swallowed.
      this.errorMessage = e?.body?.message ?? "Existing links for this quote could not be loaded.";
    } finally {
      this.loading = false;
    }
  }

  applyLink(result) {
    this.url = result.url;
    this.expiresAt = result.expiresAt;
    this.currentRecordId = result.recordId;
    this.linkOtpRequired = result.otpRequired === true;
    this.linkRecipient = result.recipientEmail;
  }

  // Existing links

  async refreshLinks() {
    try {
      this.links = await listLinks({ quoteId: this.quoteId });
      this.fileSignedSignatures();
    } catch {
      // A failure to list is not a failure to generate - leave the primary action usable.
      this.links = [];
    }
  }

  // Attaches any signature to the Quote's Files from the rep's context.
  fileSignedSignatures() {
    this.links
      .filter((link) => link.signedAt && link.signatureImage)
      .forEach((link) => {
        fileSignature({ tokenId: link.recordId }).catch(() => {
          // Nothing to tell the rep: the signature is on the token regardless, and it will be retried the next time this panel opens.
        });
      });
  }

  handleToggleOptions() {
    this.showOptions = !this.showOptions;
  }

  // Nothing at all to show yet - neither a link nor the panel's opening pitch.
  get showEmptyState() {
    return !this.loading && !this.hasLink;
  }

  // The options block is always open when there is no link: it IS the form in that case.
  get optionsVisible() {
    return !this.justGenerated && (this.showOptions || this.showEmptyState);
  }

  get hasLinks() {
    return this.links.length > 0;
  }

  // Sections hidden once a link has just been minted.

  get showSignature() {
    return this.hasSignature && !this.justGenerated;
  }

  get showLinkList() {
    return this.hasLinks && !this.justGenerated;
  }

  // Rows carry their own labels and classes so the template stays free of logic.
  get linkRows() {
    return [...this.links]
      .sort((a, b) => (a.isLive === b.isLive ? 0 : a.isLive ? -1 : 1))
      .slice(0, VISIBLE_LINKS)
      .map((link) => ({
        ...link,
        key: link.recordId,
        isRevoking: this.revokingId === link.recordId || this.deletingId === link.recordId,
        canRevoke: link.isLive,
        // Only a dead link can be removed.
        canDelete: !link.isLive && link.status !== "Signed",
        badgeClass: this.badgeClassFor(link),
        protectionLabel: describeProtection(link),
        expiryLabel: this.formatDate(link.expiresAt),
        isSigned: !!link.signedAt,
        signedLabel: link.signedAt ? `Signed by ${link.signerName ?? "the customer"} on ${this.formatDate(link.signedAt)}` : null
      }));
  }

  // Signed is its own colour rather than just "live".
  badgeClassFor(link) {
    if (link.status === "Signed") {
      return "showroom-state showroom-state_signed";
    }
    return link.isLive ? "showroom-state showroom-state_live" : "showroom-state";
  }

  // The signature to show, from the most recently signed link on this quote.
  get signedLink() {
    return this.links.find((link) => link.signedAt && link.signatureImage);
  }

  get hasSignature() {
    return !!this.signedLink;
  }

  get signatureImage() {
    return this.signedLink?.signatureImage;
  }

  // Who, their address and when, on three lines - one caption string could not be laid out.
  get signerName() {
    return this.signedLink?.signerName ?? "The customer";
  }

  get signerEmail() {
    return this.signedLink?.signerEmail;
  }

  get signedDateLabel() {
    return this.formatDate(this.signedLink?.signedAt);
  }

  // The quote has been edited.
  get configurationChanged() {
    return this.signedLink?.configurationChanged === true;
  }

  // The acceptance card turns amber when the quote has moved past it, since green would say the deal is settled.
  get signedCardClass() {
    return this.configurationChanged ? "showroom-signed showroom-signed_stale" : "showroom-signed";
  }

  get signedStateLabel() {
    return this.configurationChanged ? "Signed - quote changed since" : "Signed";
  }

  get signedStateClass() {
    return this.configurationChanged ? "showroom-signed-state showroom-signed-state_stale" : "showroom-signed-state";
  }

  get signedDateClass() {
    return this.configurationChanged ? "showroom-signed-date showroom-signed-date_stale" : "showroom-signed-date";
  }

  get hiddenLinkCount() {
    return Math.max(0, this.links.length - VISIBLE_LINKS);
  }

  get hasHiddenLinks() {
    return this.hiddenLinkCount > 0;
  }

  get hiddenLinkLabel() {
    const count = this.hiddenLinkCount;
    return `${count} older ${count === 1 ? "link" : "links"} not shown`;
  }

  async handleRevoke(event) {
    const tokenId = event.target.dataset.id;
    this.revokingId = tokenId;
    this.errorMessage = undefined;
    try {
      await revokeLink({ tokenId });
      // If the rep just killed the link on screen, take it off screen too.
      const revoked = this.links.find((link) => link.recordId === tokenId);
      if (revoked && this.url && this.currentRecordId === tokenId) {
        this.clearCurrentLink();
      }
      await this.refreshLinks();
      this.dispatchEvent(
        new ShowToastEvent({
          title: "Link revoked",
          message: "It stops working immediately.",
          variant: "success"
        })
      );
    } catch (e) {
      this.errorMessage = e?.body?.message ?? "The link could not be revoked.";
    } finally {
      this.revokingId = undefined;
    }
  }

  async handleDelete(event) {
    const tokenId = event.target.dataset.id;
    this.deletingId = tokenId;
    this.errorMessage = undefined;
    try {
      await deleteLink({ tokenId });
      await this.refreshLinks();
      this.dispatchEvent(new ShowToastEvent({ title: "Link deleted", variant: "success" }));
    } catch (e) {
      this.errorMessage = e?.body?.message ?? "The link could not be deleted.";
    } finally {
      this.deletingId = undefined;
    }
  }

  currentRecordId;
  deletingId;

  clearCurrentLink() {
    this.url = undefined;
    this.expiresAt = undefined;
    this.currentRecordId = undefined;
    this.linkOtpRequired = false;
    this.linkRecipient = undefined;
    this.copied = false;
  }

  // Generating

  get generateDisabled() {
    // Deliberately not disabled when the passcode box is ticked with no address.
    return this.working;
  }

  get generateLabel() {
    if (this.working) {
      return "Working…";
    }
    // Once a link is on screen the button's job changes.
    return this.url ? "Create link" : "Get link";
  }

  get copyLabel() {
    return this.copied ? "Copied" : "Copy";
  }

  get copyIconName() {
    return this.copied ? "utility:check" : "utility:copy";
  }

  // "Get Link" reads as a fetch.
  get generateIconName() {
    return this.url ? "utility:add" : "utility:link";
  }

  get hasLink() {
    return !!this.url;
  }

  get expiryLabel() {
    return this.formatDate(this.expiresAt);
  }

  // What the link on screen actually enforces - the rep's own settings may since have changed.
  get protectionLabel() {
    if (!this.url) {
      return null;
    }
    if (!this.linkOtpRequired) {
      return "Anyone with this link can open it";
    }
    return this.linkRecipient ? `Protected - passcode sent to ${this.linkRecipient}` : "Protected - a passcode is required";
  }

  // The create button steps aside while its own form is open, so there is one way in, not two.
  get showCreateButton() {
    return this.hasLink && !this.showOptions && !this.justGenerated;
  }

  // One heading in both states.
  get formTitle() {
    return "Create a new link";
  }

  get protectionIcon() {
    return this.linkOtpRequired ? "utility:lock" : "utility:info";
  }

  handleOtpToggle(event) {
    this.otpRequired = event.target.checked;
    this.errorMessage = undefined;
  }

  // What the switch is currently promising, in the customer's terms rather than the setting's.
  get passcodeSubLabel() {
    return this.otpRequired ? "The customer must enter a code emailed to them." : "Anyone with the link can open it.";
  }

  // Two named outcomes rather than one switch.
  handleAcceptanceChange(event) {
    this.requireNewAcceptance = event.target.value === "resign";
    this.errorMessage = undefined;
  }

  get isReferenceOnly() {
    return !this.requireNewAcceptance;
  }

  get referenceChoiceClass() {
    return this.requireNewAcceptance ? "showroom-choice" : "showroom-choice showroom-choice_selected";
  }

  // Amber, not brand blue: choosing it withdraws an acceptance the customer has already given.
  get resignChoiceClass() {
    return this.requireNewAcceptance ? "showroom-choice showroom-choice_warning" : "showroom-choice";
  }

  // The re-acceptance choice only means anything once there is an acceptance to supersede.
  get showReacceptOption() {
    return this.hasSignature;
  }

  // Shown only while re-acceptance is chosen - the reference case says its piece on its own card.
  get reacceptWarning() {
    return "This quote returns to Presented until the customer signs again. The existing signature is kept as a record.";
  }

  handleRecipientChange(event) {
    this.recipientEmail = event.target.value ?? "";
    this.errorMessage = undefined;
  }

  async handleGenerate() {
    // A link already on screen means this press is the deliberate "another one" case.
    const forceNew = !!this.url;
    this.working = true;
    this.errorMessage = undefined;
    this.copied = false;
    try {
      const result = await generateLink({
        quoteId: this.quoteId,
        otpRequired: this.otpRequired,
        recipientEmail: this.recipientEmail.trim(),
        forceNew,
        requireNewAcceptance: this.requireNewAcceptance
      });
      this.requireNewAcceptance = false;
      this.applyLink(result);
      // Collapse to the link and nothing else - the rep asked for a URL and now has it.
      this.showOptions = false;
      this.justGenerated = true;
      await this.refreshLinks();
    } catch (e) {
      this.errorMessage = e?.body?.message ?? "The link could not be generated.";
    } finally {
      this.working = false;
    }
  }

  async handleCopy() {
    try {
      await navigator.clipboard.writeText(this.url);
      this.copied = true;
      // The label reverts after a moment so the button reads as usable for a second copy.
      window.clearTimeout(this.copiedTimer);
      // eslint-disable-next-line @lwc/lwc/no-async-operation
      this.copiedTimer = window.setTimeout(() => {
        this.copied = false;
      }, COPIED_RESET_MS);
      this.dispatchEvent(new ShowToastEvent({ title: "Link copied", variant: "success" }));
    } catch {
      // Clipboard access is blocked in some browser/LWS combinations.
      this.errorMessage = "Copy was blocked by the browser - select the link and copy it manually.";
    }
  }

  formatDate(value) {
    if (!value) {
      return null;
    }
    return new Date(value).toLocaleDateString(undefined, {
      year: "numeric",
      month: "long",
      day: "numeric"
    });
  }
}
