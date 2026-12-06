// Developed by Aadhar Agarwal
// Post-install setup page that shows each step's live status and runs the automated ones.

import { LightningElement, track } from "lwc";
import MOSAIC_LOGO from "@salesforce/contentAssetUrl/Mosaic_Logo";
import getSetupSteps from "@salesforce/apex/ConfiguratorSetupService.getSetupSteps";
import applyAccess from "@salesforce/apex/ConfiguratorSetupService.applyAccess";
import saveAdminSettings from "@salesforce/apex/ConfiguratorSetupService.saveAdminSettings";
import applyDocumentBuilderAccess from "@salesforce/apex/ConfiguratorSetupService.applyDocumentBuilderAccess";
import applyFlowActivation from "@salesforce/apex/ConfiguratorSetupService.applyFlowActivation";
import setManualStepComplete from "@salesforce/apex/ConfiguratorSetupService.setManualStepComplete";
import testCallout from "@salesforce/apex/ConfiguratorSetupService.testCallout";
import createQuoteDocumentTemplate from "@salesforce/apex/ConfiguratorSetupService.createQuoteDocumentTemplate";
import getSeedStepNames from "@salesforce/apex/DemoProductSeeder.getSeedStepNames";
import runSeedStep from "@salesforce/apex/DemoProductSeeder.runSeedStep";

const STATUS_DONE = "done";
const STATUS_ACTION = "action";
const STATUS_MANUAL = "manual";
const STATUS_CONFIRMED = "confirmed";

const STATUS_LABEL = { done: "Done", action: "Action needed", manual: "Check manually", confirmed: "Marked complete" };

export default class ConfiguratorSetupGuide extends LightningElement {
  @track steps = [];
  @track seedResults = [];
  isLoading = true;
  seedRunning = false;
  errorMessage;
  noticeMessage;
  baseUrlInput = "";
  expiryInput = 30;
  logoUrl = MOSAIC_LOGO;

  connectedCallback() {
    this.load();
  }

  async load() {
    this.isLoading = true;
    this.errorMessage = undefined;
    try {
      const raw = await getSetupSteps();
      this.steps = raw.map((step) => this.decorate(step));
      const configured = raw.find((step) => step.key === "adminSetting");
      if (configured && configured.status !== STATUS_ACTION) {
        this.baseUrlInput = "";
      }
    } catch (error) {
      this.errorMessage = this.readError(error);
    } finally {
      this.isLoading = false;
    }
  }

  decorate(step) {
    const isDone = step.status === STATUS_DONE;
    const isAction = step.status === STATUS_ACTION;
    const isManual = step.status === STATUS_MANUAL;
    const isConfirmed = step.status === STATUS_CONFIRMED;
    const complete = isDone || isConfirmed;
    const walkthroughItems = (step.walkthrough || []).map((item, index) => {
      const segments = (item.path || "")
        .split("/")
        .map((label) => label.trim())
        .filter((label) => label.length > 0)
        .map((label, segmentIndex) => ({ id: `${step.key}-${index}-${segmentIndex}`, label }));
      return { id: `${step.key}-${index}`, number: index + 1, text: item.text, segments, hasPath: segments.length > 0 };
    });
    return {
      ...step,
      statusLabel: STATUS_LABEL[step.status] || STATUS_LABEL.manual,
      badgeClass: `guide__badge guide__badge_${step.status}`,
      cardClass: complete ? "guide__step guide__step_done" : "guide__step",
      markerClass: complete ? "guide__marker guide__marker_done" : "guide__marker",
      marker: complete ? "✓" : String(step.position),
      walkthroughItems,
      hasWalkthrough: walkthroughItems.length > 0,
      showAction: isAction && !!step.actionLabel,
      showSettingsForm: isAction && step.key === "adminSetting",
      showAccessAction: isAction && (step.key === "licences" || step.key === "permissionSet"),
      showDocBuilderAction: isAction && step.key === "documentBuilder",
      showFlowActivationAction: isAction && step.key === "flowRegistration",
      showTestCallout: step.key === "namedCredential",
      showCreateTemplate: isManual && step.key === "documentTemplate",
      showMarkComplete: isManual && step.key !== "namedCredential" && step.key !== "documentTemplate",
      showUnmark: isConfirmed,
      showLoadDemoData: step.key === "productData"
    };
  }

  isComplete(step) {
    return step.status === STATUS_DONE || step.status === STATUS_CONFIRMED;
  }

  get doneCount() {
    return this.steps.filter((step) => this.isComplete(step)).length;
  }

  get progressLabel() {
    return `${this.doneCount} of ${this.steps.length} complete`;
  }

  async handleTestCallout() {
    await this.runAction(() => testCallout());
  }

  async handleCreateTemplate() {
    await this.runAction(() => createQuoteDocumentTemplate());
  }

  get progressStyle() {
    const total = this.steps.length || 1;
    return `width: ${Math.round((this.doneCount / total) * 100)}%;`;
  }

  get hasSteps() {
    return this.steps.length > 0;
  }

  get hasSeedResults() {
    return this.seedResults.length > 0;
  }

  get loadDemoButtonLabel() {
    return this.seedRunning ? "Loading..." : "Load Demo Product Data";
  }

  handleRefresh() {
    this.noticeMessage = undefined;
    this.load();
  }

  handleBaseUrlChange(event) {
    this.baseUrlInput = event.target.value;
  }

  handleExpiryChange(event) {
    this.expiryInput = event.target.value;
  }

  async handleApplyAccess() {
    await this.runAction(() => applyAccess());
  }

  async handleApplyDocumentBuilder() {
    await this.runAction(() => applyDocumentBuilderAccess());
  }

  async handleActivateFlow() {
    await this.runAction(() => applyFlowActivation());
  }

  async handleMarkComplete(event) {
    const key = event.currentTarget.dataset.key;
    await this.runAction(() => setManualStepComplete({ stepKey: key, completed: true }));
  }

  async handleUnmark(event) {
    const key = event.currentTarget.dataset.key;
    await this.runAction(() => setManualStepComplete({ stepKey: key, completed: false }));
  }

  async handleSaveSettings() {
    const expiry = this.expiryInput === "" || this.expiryInput === null ? null : Number(this.expiryInput);
    await this.runAction(() => saveAdminSettings({ baseUrl: this.baseUrlInput, expiryDays: expiry }));
  }

  // Runs the packaged demo product's setup scripts one at a time, showing progress as each finishes.
  async handleLoadDemoData() {
    this.seedRunning = true;
    this.errorMessage = undefined;
    this.noticeMessage = undefined;
    this.seedResults = [];
    try {
      const names = await getSeedStepNames();
      const results = [];
      for (const name of names) {
        results.push({ name, state: "running", statusLabel: "Running..." });
        this.seedResults = [...results];
        // eslint-disable-next-line no-await-in-loop
        const outcome = await runSeedStep({ stepName: name });
        results[results.length - 1] = {
          name,
          state: outcome.success ? "ok" : "failed",
          statusLabel: outcome.success ? "Done" : `Failed: ${outcome.message}`
        };
        this.seedResults = [...results];
        if (!outcome.success) {
          this.errorMessage = `Demo data load stopped at "${name}": ${outcome.message}`;
          this.seedRunning = false;
          return;
        }
      }
      this.noticeMessage = "Demo product data loaded.";
      await this.load();
    } catch (error) {
      this.errorMessage = this.readError(error);
    } finally {
      this.seedRunning = false;
    }
  }

  async runAction(operation) {
    this.isLoading = true;
    this.errorMessage = undefined;
    this.noticeMessage = undefined;
    try {
      this.noticeMessage = await operation();
      await this.load();
    } catch (error) {
      this.errorMessage = this.readError(error);
      this.isLoading = false;
    }
  }

  readError(error) {
    if (!error) {
      return "Something went wrong.";
    }
    const bodies = Array.isArray(error.body) ? error.body : [error.body];
    const messages = [];
    for (const body of bodies) {
      if (!body) {
        continue;
      }
      if (typeof body === "string") {
        messages.push(body);
        continue;
      }
      if (body.message) {
        messages.push(body.message);
      }
      // A DML failure arrives as pageErrors/fieldErrors with no top-level message.
      (body.pageErrors || []).forEach((item) => messages.push(item.message));
      Object.values(body.fieldErrors || {}).forEach((items) => items.forEach((item) => messages.push(item.message)));
    }
    if (messages.length > 0) {
      return messages.join(" ");
    }
    if (typeof error.message === "string" && error.message) {
      return error.message;
    }
    try {
      return JSON.stringify(error);
    } catch {
      return "Something went wrong.";
    }
  }
}
