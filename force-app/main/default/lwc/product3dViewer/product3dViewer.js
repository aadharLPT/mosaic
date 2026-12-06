// Developed by Aadhar Agarwal
// Three.js viewer that renders the configured product inside the RCA configurator and the Virtual Showroom.

import { LightningElement, api, wire } from "lwc";
import { publish, subscribe, unsubscribe, MessageContext } from "lightning/messageService";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
// The platform message channel RCA's own configurator components talk on.
import CONFIGURATOR_CHANNEL from "@salesforce/messageChannel/lightning__productConfigurator_notification";
import { RefreshEvent } from "lightning/refresh";
import { loadScript } from "lightning/platformResourceLoader";
import THREEJS from "@salesforce/resourceUrl/threejs";
import saveConfiguration from "@salesforce/apex/ConfigurationSnapshotService.saveConfiguration";
import getViewerConfig from "@salesforce/apex/ProductConfigProvider.getViewerConfig";
import getViewerConfigForProduct from "@salesforce/apex/ProductConfigProvider.getViewerConfigForProduct";
import isPlacementModeEnabled from "@salesforce/apex/ProductConfigProvider.isPlacementModeEnabled";
import { createBridge, findSharedContextId } from "c/configuratorBridge";
import { parseInstance, computeSlotStack } from "./viewerModel";

const SLOT_UNIT_HEIGHT = 0.18;
// Viewport px kept clear below a pinned panel for the configurator's own footer, which sits outside the scrolling area.
const PIN_FOOTER_ALLOWANCE = 150;
// The canvas never shrinks below this to fit a pin; past it the model is no longer legible.
const PIN_MIN_STAGE_HEIGHT = 220;
// How long after a resize the pin stops measuring, long enough for a browser zoom's reflow to settle.
const PIN_RESIZE_QUIET_MS = 350;
// How often the pinned panel checks whether something is drawn over its top, and how far down it probes in what steps.
const PIN_COVER_INTERVAL_MS = 250;
const PIN_COVER_MAX = 240;
const PIN_COVER_STEP = 6;
const PLACEHOLDER_COLOR = 0xaa4444;
const FRAME_PLACEHOLDER_COLOR = 0x9a9a9a;
const FRAME_OPACITY = 0.18;

// A near-white scene with black linework.
const SCENE_BACKGROUND = 0xfafaf9;
const EDGE_LINE_COLOR = 0x111111;

// Slow enough to read the model by, not so slow it looks stuck.
const AUTO_ROTATE_SPEED = 1.2;

// How much of the remaining camera distance and target gap to close each frame.
const CAMERA_EASE = 0.15;
// Below this fraction of the goal distance the ease is finished and snaps the last sliver.
const CAMERA_SETTLE_RATIO = 0.002;
// Points sampled around the model's swept circle when fitting.
const CAMERA_FIT_RING_SAMPLES = 12;
// Normalised screen edge the fitted model may reach; 0.96 leaves a sliver so a hotspot dot on the outline is not clipped.
const CAMERA_FIT_EDGE = 0.96;

// How steeply the camera must look down before a drag slides along the ground rather than along the screen.
const PLAN_VIEW_MIN_TILT = 0.25;

// How far outside the base product's bounding box a part may be dragged, as a fraction of the model's largest dimension.
const DRAG_LEASH = 1.5;

// How upward-facing a surface must be to count as somewhere a part can be set down.
const SURFACE_UP_MIN = 0.5;

// How long to wait for the Data Manager to publish rootProductId before saying so.
const IDENTITY_WAIT_MS = 30000;

// How long to wait for the Data Manager to republish its line list so a deselect can name the line it removes.
const LINE_ID_WAIT_INTERVAL_MS = 150;
const LINE_ID_WAIT_ATTEMPTS = 8;

// Gap between chips, matching the CSS, so the fit is measured against the real layout.
const CHIP_GAP_PX = 5;

// Roughly how wide the positions panel is, for placing it before it has been measured.
const PANEL_WIDTH = 380;

// How long a Copy button reads "Copied" before returning to its label.
const COPIED_FEEDBACK_MS = 1400;

// Hotspot pills: a labelled marker over each component's position.
const HOTSPOT_SELECTED_CLASS = "hotspot hotspot_selected";
const HOTSPOT_AVAILABLE_CLASS = "hotspot hotspot_available";

// Pill appearance is applied inline rather than from product3dViewer.css.
const HOTSPOT_BASE_STYLE = [
  "position:absolute",
  "top:0",
  "left:0",
  "pointer-events:auto",
  // A white ring keeps a small dot readable against the model behind it, whatever colour it is.
  "border:2px solid #ffffff",
  "border-radius:999px",
  "font-size:0.7rem",
  "font-weight:600",
  "line-height:1.45",
  "color:#ffffff",
  "white-space:nowrap",
  "cursor:pointer",
  "box-shadow:0 1px 3px rgba(0,0,0,0.35)",
  "display:flex",
  "align-items:center",
  "justify-content:center",
  "box-sizing:border-box",
  "transition:width 0.12s ease, height 0.12s ease, padding 0.12s ease"
].join(";");

// Collapsed footprint.
const HOTSPOT_DOT_SIZE = "15px";

// How solid an add-on looks in placement mode when it is not on the configuration.
const GHOST_OPACITY = 0.35;

// What a fully-metallic material is dialled back to when the scene has nothing for it to reflect.
const UNLIT_METALNESS = 0.05;
const UNLIT_ROUGHNESS = 0.72;
const FULLY_METALLIC = 0.9;
const ENV_MAP_INTENSITY = 0.5;

// Green means "on the configuration", blue means "available" - RCA's checkbox, restated.
const HOTSPOT_SELECTED_BACKGROUND = "#2e844a";
const HOTSPOT_AVAILABLE_BACKGROUND = "#0176d3";
// Model units short of the anchor the occlusion ray stops, so the surface the anchor sits on does not count as cover.
const HOTSPOT_OCCLUSION_TOLERANCE = 0.03;
// How far (model units) the enclosure test looks for body geometry in each axis direction before calling a mounting point open on that side.
const HOTSPOT_ENCLOSURE_REACH = 1.5;
// How close to a face of the body's box an anchor must be to take that face's normal as its mounting direction.
const HOTSPOT_FACE_SNAP = 0.05;
// Cosine below which a mounting face counts as turned away from the camera; 0.12 is about 83 degrees.
const HOTSPOT_FACING_MIN = 0.12;
// Minimum ms between occlusion passes while the camera moves.
const HOTSPOT_OCCLUSION_INTERVAL_MS = 120;
// Fraction of the body's smallest dimension the camera ray must travel inside the body's box before the anchor for the body to count as covering it.
const HOTSPOT_BODY_ENTRY_FRACTION = 0.3;

// Compiled Target_Node__c patterns, keyed by the authored string, because styling traverses every mesh on every rebuild.
// Makes a freshly loaded GLB renderable when it ships no materials of its own.
function prepareLoadedModel(root) {
  if (!root?.traverse) {
    return root;
  }
  root.traverse((object) => {
    if (!object.isMesh) {
      return;
    }
    const hasVertexColors = !!object.geometry?.attributes?.color;
    const originals = Array.isArray(object.material) ? object.material : [object.material];
    const prepared = originals.map((material) => {
      if (!material?.clone) {
        return material;
      }
      const own = material.clone();
      if (hasVertexColors && !own.vertexColors) {
        own.vertexColors = true;
      }
      // Only when there is genuinely nothing to reflect.
      if (typeof own.metalness === "number" && own.metalness > FULLY_METALLIC && !own.envMap && !own.metalnessMap) {
        own.metalness = UNLIT_METALNESS;
        if (typeof own.roughness === "number" && own.roughness >= 1) {
          own.roughness = UNLIT_ROUGHNESS;
        }
      }
      // The studio environment is bright by design (it is what reflections show).
      if (typeof own.envMapIntensity === "number") {
        own.envMapIntensity = ENV_MAP_INTENSITY;
      }
      own.needsUpdate = true;
      return own;
    });
    object.material = Array.isArray(object.material) ? prepared : prepared[0];
  });
  return root;
}

const NODE_MATCHER_CACHE = new Map();

// Turns an authored node pattern into a matcher, or null when nothing was authored.
function nodeNameMatcher(pattern) {
  const authored = typeof pattern === "string" ? pattern.trim() : "";
  if (!authored) {
    return null;
  }
  if (!NODE_MATCHER_CACHE.has(authored)) {
    const alternatives = authored
      .split("|")
      .map((part) => part.trim())
      .filter(Boolean)
      .map((part) => part.replace(/[.*+?^${}()[\]\\]/g, (ch) => (ch === "*" ? "[\\s\\S]*" : "\\" + ch)));
    NODE_MATCHER_CACHE.set(authored, alternatives.length ? new RegExp("^(?:" + alternatives.join("|") + ")$", "i") : null);
  }
  return NODE_MATCHER_CACHE.get(authored);
}

// The colour one mesh should take, given every active colour rule.
function pickStyleColor(rules, scopes, nodeName) {
  const name = nodeName || "";
  for (const scope of [...scopes, "*"]) {
    const inScope = rules.filter((rule) => rule.target === scope);
    const patterned = inScope.find((rule) => rule.match && rule.match.test(name));
    if (patterned) {
      return patterned.hex;
    }
    // A patterned rule that did NOT match must not fall through to painting this mesh.
    const blanket = inScope.find((rule) => !rule.match);
    if (blanket) {
      return blanket.hex;
    }
  }
  return null;
}

export default class Product3dViewer extends LightningElement {
  // Bind to S01_DataManager.rootProductId, the Product2 Id of the bundle being configured.
  @api
  get rootProductId() {
    return this._rootProductId;
  }
  set rootProductId(value) {
    this._rootProductId = value;
    // A setter rather than a plain field.
    if (value && this.sceneReady) {
      this.startConfiguration();
    }
  }
  _rootProductId;

  // Optional override and offline fallback, needed only where no Data Manager exists.
  @api productFamily;
  @api transactionId;
  @api transactionLineId;
  @api accountId;
  @api useMockBridge = false;

  // Read-only reuse, for the guest Virtual Showroom.
  @api readOnly = false;

  // Viewer config supplied by the host.
  @api presetConfigJson;

  // The saved configuration, as written by ConfigurationSnapshotService.
  @api presetSelectionJson;

  // Admin-only authoring mode, off for a sales rep, who gets the camera and Save Snapshot but never moves a part.
  @api placementMode = false;

  // True or false from the Custom Setting, or null when no record exists.
  placementSettingEnabled = null;
  placementSettingLoaded = false;

  // Reads the Configurator_Admin__c hierarchy Custom Setting, a checkbox an admin ticks in Setup with no deploy and no Flow Builder edit.
  async loadPlacementSetting() {
    try {
      const enabled = await isPlacementModeEnabled();
      this.placementSettingEnabled = enabled === null || enabled === undefined ? null : enabled === true;
    } catch {
      // A failed read must neither hand out an admin tool nor show a rep an error over one button.
      this.placementSettingEnabled = null;
    }
    this.placementSettingLoaded = true;
    if (!this.showPlacementControls && this.placementActive) {
      // Revoked: never strand anyone in authoring mode, where a dot drags instead of selecting.
      this.placementActive = false;
      this.placementPanelOpen = false;
      this.renderScene();
    }
  }

  // Whether the Arrange switch - and everything it reveals - exists on screen at all.
  get showPlacementControls() {
    if (this.readOnly) {
      return false; // never an authoring surface on a customer-facing page
    }
    if (!this.placementSettingLoaded) {
      return false; // hidden until known: an admin tool must never flash up for a rep
    }
    return this.placementSettingEnabled === null ? this.placementMode === true : this.placementSettingEnabled;
  }

  // The live mode, flipped from the header.
  placementActive = false;

  // Every part's transform, for the "all coordinates" panel.
  placementList = [];
  placementPanelOpen = false;
  // Which Copy button most recently succeeded, so it can say so.
  copiedKey = null;
  copiedTimer;
  // Where the panel opens, measured from the canvas each time it is shown.
  panelBase = { x: 0, y: 0 };
  // How far it has been dragged from there.
  panelOffset = { x: 0, y: 0 };
  panelDrag = null;
  // How many chips currently fit; the rest collapse into the "+N more" marker.
  visibleChipCount = 0;
  // Bind to S01_DataManager.contextMetadata.
  @api nativeContextMetadata;
  // Deprecated and unused: the bridge opens its own session per mutation.
  @api nativeContextId;
  @api pendingAddedNodes;

  // Bind to S01_DataManager.salesTransactionItems, the Data Manager's live line list.
  @api nativeSalesTransactionItems;

  errorMessage;
  // Transient result of the last Save Snapshot, shown in the toolbar.
  snapshotInProgress = false;
  // Transient confirmation after a manual capture.
  snapshotSavedAt;
  // Gear menu holding the mode toggles (rotation, Arrange).
  toolsMenuOpen = false;
  // True while a selection change is in flight.
  isApiInProgress = false;
  model = { steps: [], violations: [], frame: null, mode: null, totalAmount: null };

  viewerConfig;
  bridge;
  initStarted = false;
  // Scene is built and rendering - set before the product is necessarily known.
  sceneReady = false;
  // Config load has begun.
  configStarted = false;
  identityTimer;

  scene;
  camera;
  renderer;
  controls;
  contentGroup;
  animationFrameId;
  resizeObserver;
  // Where the panel naturally sits at scroll zero (viewport px), the highest top ever observed; null until first measured.
  pinTop = null;
  pinned = false;
  // The scroll container above this component; undefined until looked for, null when none was found.
  pinScroller;
  // How far a fixed position lands from where it was asked to go, learned by measuring.
  pinOffset = { x: 0, y: 0 };
  // No pin measurements until this time, so a reflow after resize or zoom is never mistaken for a scroll.
  pinQuietUntil = 0;
  // The canvas's unshrunk height, captured as a pin begins, and the body's non-canvas part, refreshed every frame.
  pinNaturalStage = 0;
  pinChromeHeight = 0;
  // Pixels the pinned panel is pushed down to clear something drawn over its top, such as the configurator's expanded message bar.
  pinCoverOffset = 0;
  pinCoverCheckedAt = 0;
  assetCache = new Map();
  cameraFramed = false;
  // Pending framing the render loop is easing toward; null when the camera is settled.
  cameraGoal = null;

  // Starts still: a model already turning when the screen opens gives no stable first look, and every selection then lands on a moving target.
  autoRotate = false;

  // The configured product's real name, from RCA's catalog.
  productName;

  // `{ element, object }` per rendered hotspot pill - the DOM node and the mesh it tracks.
  hotspotEntries = [];

  // Whether the hotspot layer is shown, which is a view preference only.
  hotspotsVisible = false;

  // Attribute values come from three places and must be merged rather than replaced.
  defaultAttributeValues = {};
  persistedAttributeValues = {};
  channelAttributeValues = {};

  get attributeValues() {
    return {
      ...this.defaultAttributeValues,
      ...this.persistedAttributeValues,
      ...this.channelAttributeValues
    };
  }

  // ProductRelatedComponent Id -> option code, supplied by the bridge from RCA's catalog.
  optionCodeByRelatedComponentId = {};

  // The bundle's own quote line - key[0] of a deselect message.
  rootLineId = null;

  // Option code -> Product2 Id, for recognising an option inside the live line list.
  productIdByOptionCode = {};

  // How the viewer learns about changes made in RCA's own panels.
  @wire(MessageContext) messageContext;
  channelSubscription;

  connectedCallback() {
    // Read-only has no RCA session to listen to, and a guest context has no message channel at all, where subscribing throws.
    if (!this.useMockBridge && !this.readOnly) {
      this.channelSubscription = subscribe(this.messageContext, CONFIGURATOR_CHANNEL, (message) => this.applyChannelMessage(message));
    }
    document.addEventListener("click", this.dismissToolsMenu);
    document.addEventListener("keydown", this.dismissToolsMenu);
    // Deliberately not awaited, since it gates one button.
    if (!this.readOnly) {
      this.loadPlacementSetting();
      window.addEventListener("resize", this.handleWindowResize);
      // Capturing, because scroll does not bubble and the configurator scrolls an inner container rather than the window.
      document.addEventListener("scroll", this.handleAnyScroll, true);
    }
  }

  // Keeps the model on screen while the rest of the configurator scrolls; runs every frame from animate().
  pinToViewport() {
    const placeholder = this.template.querySelector(".viewer-pin");
    const body = this.template.querySelector(".viewer-pin__body");
    const stage = this.template.querySelector(".viewer-stage");
    if (!placeholder || !body || !stage) {
      return;
    }
    if (Date.now() < this.pinQuietUntil) {
      return;
    }
    const rect = placeholder.getBoundingClientRect();
    if (rect.width === 0) {
      return;
    }
    const scroller = this.findScroller();
    let naturalTop;
    let visibleBottom;
    if (scroller) {
      const scrollerRect = scroller.getBoundingClientRect();
      naturalTop = rect.top + scroller.scrollTop;
      visibleBottom = scrollerRect.bottom;
    } else {
      if (this.pinTop === null || rect.top > this.pinTop) {
        this.pinTop = rect.top;
      }
      naturalTop = this.pinTop;
      visibleBottom = window.innerHeight - PIN_FOOTER_ALLOWANCE;
    }
    // Pinned at scroll zero as well, so there is no hand-over frame when scrolling starts.
    if (naturalTop - rect.top > -1) {
      if (!this.pinned) {
        stage.style.height = "";
        this.pinNaturalStage = stage.offsetHeight;
      }
      // The configurator's message bar expands over the top of the scroll area when a warning appears.
      if (this.pinned) {
        this.pinCoverOffset = this.measureCover(body, rect.left, naturalTop);
      }
      const top = naturalTop + this.pinCoverOffset;
      // The non-canvas part changes when an alert appears above the canvas, so it is re-read every frame.
      this.pinChromeHeight = body.offsetHeight - stage.offsetHeight;
      const room = visibleBottom - top - this.pinChromeHeight;
      const naturalStage = this.pinNaturalStage;
      const stageHeight = Math.max(PIN_MIN_STAGE_HEIGHT, Math.min(naturalStage, Math.floor(room)));
      stage.style.height = stageHeight < naturalStage ? `${stageHeight}px` : "";
      placeholder.style.height = `${this.pinChromeHeight + naturalStage}px`;
      body.style.position = "fixed";
      body.style.top = `${top - this.pinOffset.y}px`;
      body.style.left = `${rect.left - this.pinOffset.x}px`;
      body.style.width = `${rect.width}px`;
      body.style.zIndex = "1";
      this.pinned = true;
      const landed = body.getBoundingClientRect();
      const dx = landed.left - rect.left;
      const dy = landed.top - top;
      if (Math.abs(dx) > 0.5 || Math.abs(dy) > 0.5) {
        this.pinOffset = { x: this.pinOffset.x + dx, y: this.pinOffset.y + dy };
        body.style.top = `${top - this.pinOffset.y}px`;
        body.style.left = `${rect.left - this.pinOffset.x}px`;
      }
    } else if (this.pinned) {
      this.unpin();
    }
  }

  // How many pixels of the pinned panel's top are covered by something that is not ours, probed with the hit-test stack a few times a second.
  measureCover(body, left, top) {
    const now = Date.now();
    if (now - this.pinCoverCheckedAt < PIN_COVER_INTERVAL_MS) {
      return this.pinCoverOffset;
    }
    this.pinCoverCheckedAt = now;
    try {
      // Measured with the panel at its uncovered position.
      body.style.top = `${top - this.pinOffset.y}px`;
      const x = left + Math.min(40, body.offsetWidth / 2);
      const ownPanel = this.template.querySelector(".placement-panel");
      const covered = (y) => {
        const stack = document.elementsFromPoint(x, y);
        const index = stack.indexOf(body);
        if (index < 0) {
          return false;
        }
        return stack.slice(0, index).some((element) => !body.contains(element) && !(ownPanel && ownPanel.contains(element)));
      };
      let offset = 0;
      while (offset < PIN_COVER_MAX && covered(top + offset + 2)) {
        offset += PIN_COVER_STEP;
      }
      return offset;
    } catch {
      return this.pinCoverOffset;
    }
  }

  unpin() {
    this.pinCoverOffset = 0;
    const placeholder = this.template.querySelector(".viewer-pin");
    const body = this.template.querySelector(".viewer-pin__body");
    const stage = this.template.querySelector(".viewer-stage");
    if (placeholder) {
      placeholder.style.height = "";
    }
    if (stage) {
      stage.style.height = "";
    }
    if (body) {
      body.style.position = "";
      body.style.top = "";
      body.style.left = "";
      body.style.width = "";
      body.style.zIndex = "";
    }
    this.pinned = false;
  }

  // The nearest scrolling ancestor, by walking up through shadow roots and then by the hit-test stack under the panel.
  findScroller() {
    if (this.pinScroller !== undefined) {
      return this.pinScroller;
    }
    let found = null;
    try {
      let node = this.template.host;
      for (let depth = 0; node && depth < 60; depth += 1) {
        node = node.parentNode || null;
        if (node && !node.tagName && node.host) {
          node = node.host;
        }
        if (!node || !node.tagName) {
          break;
        }
        if (this.isScrollable(node)) {
          found = node;
          break;
        }
      }
    } catch {
      found = null;
    }
    if (!found) {
      try {
        const rect = this.template.host.getBoundingClientRect();
        const x = rect.left + rect.width / 2;
        const y = rect.top + Math.min(rect.height / 2, 40);
        // An off-screen point hits nothing, so the lookup stays unresolved and is retried next frame.
        if (x < 0 || y < 0 || x > window.innerWidth || y > window.innerHeight) {
          return null;
        }
        const stack = document.elementsFromPoint(x, y);
        let outside = false;
        for (const node of stack) {
          if (node === this.template.host) {
            outside = true;
          } else if (outside && this.isScrollable(node)) {
            found = node;
            break;
          }
        }
      } catch {
        found = null;
      }
    }
    this.pinScroller = found;
    return found;
  }

  isScrollable(node) {
    const overflowY = window.getComputedStyle(node).overflowY;
    return (overflowY === "auto" || overflowY === "scroll" || overflowY === "overlay") && node.scrollHeight > node.clientHeight + 1;
  }

  // Resize, which browser zoom also fires: forgets everything learned and waits out the reflow before measuring again.
  handleWindowResize = () => {
    this.pinTop = null;
    this.pinScroller = undefined;
    this.pinOffset = { x: 0, y: 0 };
    this.pinQuietUntil = Date.now() + PIN_RESIZE_QUIET_MS;
    if (this.pinned) {
      this.unpin();
    }
  };

  // Takes the scrolled element as the scroll container when it spans this panel horizontally and is taller than it.
  handleAnyScroll = (event) => {
    if (this.pinScroller) {
      return;
    }
    const target = event.target;
    if (!target || target === document || typeof target.getBoundingClientRect !== "function") {
      return;
    }
    try {
      const placeholder = this.template.querySelector(".viewer-pin");
      if (!placeholder || !this.isScrollable(target)) {
        return;
      }
      const own = placeholder.getBoundingClientRect();
      const candidate = target.getBoundingClientRect();
      if (candidate.left <= own.left + 1 && candidate.right >= own.right - 1 && candidate.height > own.height + 40) {
        this.pinScroller = target;
      }
    } catch {
      // An element that refuses measurement cannot be the container.
    }
  };

  // Applies a change RCA published on its own configurator channel.
  applyChannelMessage(message) {
    // RCA announces a drill-down into a component with a navigate message.
    if (message?.action === "navigate") {
      const wasDrilledIn = !!this.drilledIntoLineId;
      this.drilledIntoLineId = message.type === "configure" ? (message.key?.[1] ?? null) : null;
      // Leaving the component clears the notice.
      if (wasDrilledIn && !this.drilledIntoLineId) {
        this.errorMessage = undefined;
      }
      return;
    }

    if (message?.action !== "valueChanged" || !Array.isArray(message.data)) {
      return;
    }
    const changedAttributeIds = [];
    let touchedSelection = false;
    message.data.forEach((change) => {
      if (change?.field === "AttributeField" && change.attributeId) {
        this.channelAttributeValues = {
          ...this.channelAttributeValues,
          [change.attributeId]: change.value
        };
        changedAttributeIds.push(change.attributeId);
      } else if (change?.field === "isSelected" && change.productRelatedComponentId) {
        touchedSelection = this.applySelectionFromChannel(change) || touchedSelection;
      }
    });
    if (touchedSelection) {
      // A full rebuild also re-applies attribute styling, so no need to do both.
      this.renderScene();
    } else if (changedAttributeIds.length) {
      // Rebuild only when the attribute that actually changed can move or replace geometry.
      if (changedAttributeIds.some((id) => this.attributeAffectsGeometry(id))) {
        this.renderScene();
      } else {
        this.applyAttributeStyling();
      }
    }
  }

  // Whether any value of this attribute changes geometry rather than just colour.
  attributeAffectsGeometry(attributeId) {
    const valueStyles = this.viewerConfig?.attributes?.[attributeId]?.valueStyles ?? {};
    // One value may carry several styles, hence the flatten.
    return Object.values(valueStyles)
      .flatMap((style) => (Array.isArray(style) ? style : [style]))
      .some((style) => !!(style?.assetUrl || style?.attachOffset || style?.attachRotation));
  }

  // Applies an option select or deselect the user made in RCA's own Option Groups panel.
  applySelectionFromChannel(change) {
    const optionCode = this.optionCodeByRelatedComponentId?.[change.productRelatedComponentId];
    if (!optionCode) {
      return false;
    }
    const selected = change.value === true || change.value === "true";

    // The line id is re-derived each time so a deselect never addresses a line that was already deleted.
    const lineId = selected ? (change.key?.[1] ?? null) : null;

    // Only a change in what is selected needs the scene rebuilt, since a line-id correction alone changes nothing visible.
    let selectionChanged = false;
    this.model = {
      ...this.model,
      steps: this.model.steps.map((step) => ({
        ...step,
        options: step.options.map((option) => {
          if (option.optionCode !== optionCode) {
            return option;
          }
          if (option.selected === selected && option.lineId === lineId) {
            return option;
          }
          selectionChanged = selectionChanged || option.selected !== selected;
          return { ...option, selected, lineId };
        })
      }))
    };
    return selectionChanged;
  }

  // Recolours the rendered geometry from the current attribute values.
  applyAttributeStyling() {
    if (!this.contentGroup || !window.THREE) {
      return;
    }
    // `target` comes from the metadata record: 'frame', a step key, an option code, or blank for everything.
    const rules = [];
    this.activeAttributeStyles().forEach((style) => {
      if (style.colorHex) {
        rules.push({
          target: style.target ?? "*",
          hex: style.colorHex,
          match: nodeNameMatcher(style.targetNode)
        });
      }
    });

    this.contentGroup.traverse((object) => {
      if (!object.isMesh || !object.material) {
        return;
      }
      const hex = pickStyleColor(rules, this.targetScopesOf(object), object.name);
      const color = hex ? new window.THREE.Color(hex) : null;
      // Color_Hex__c is authored in sRGB.
      if (color && this.renderer?.outputEncoding === window.THREE.sRGBEncoding && color.convertSRGBToLinear) {
        color.convertSRGBToLinear();
      }

      const materials = Array.isArray(object.material) ? object.material : [object.material];
      materials.forEach((material) => {
        if (!material.color) {
          return;
        }
        // Loaded GLBs are shared via assetCache and mutated in place.
        if (!material.userData.originalColor) {
          material.userData.originalColor = material.color.clone();
          material.userData.originalVertexColors = !!material.vertexColors;
        }
        // A styled colour replaces the model's own rather than tinting it.
        const wantsVertexColors = color ? false : material.userData.originalVertexColors;
        if (!!material.vertexColors !== wantsVertexColors) {
          material.vertexColors = wantsVertexColors;
          material.needsUpdate = true;
        }
        material.color.copy(color ?? material.userData.originalColor);
      });
    });
  }

  // Every style the current attribute values resolve to, in attribute order.
  activeAttributeStyles() {
    const attributes = this.viewerConfig?.attributes ?? {};
    const values = this.attributeValues;
    // One value may carry SEVERAL styles - a base-product variant states where each add-on sits on it - so this flattens.
    return Object.keys(values).flatMap((attributeId) => {
      const forValue = attributes[attributeId]?.valueStyles?.[values[attributeId]];
      if (Array.isArray(forValue)) {
        return forValue;
      }
      return forValue ? [forValue] : [];
    });
  }

  // The model an attribute value substitutes in for a target, or null when no attribute changes that target's geometry.
  attributeAssetFor(...targets) {
    const styles = this.activeAttributeStyles().filter((style) => style.assetUrl);
    // Most specific target first.
    for (const target of targets) {
      if (!target) {
        continue;
      }
      const match = styles.find((style) => style.target === target);
      if (match) {
        return match.assetUrl;
      }
    }
    return styles.find((style) => !style.target)?.assetUrl ?? null;
  }

  // The position an attribute value wants for the component it replaces.
  attributeRotationFor(...targets) {
    const styles = this.activeAttributeStyles().filter((style) => style.attachRotation);
    for (const target of targets) {
      if (target) {
        const match = styles.find((style) => style.target === target);
        if (match) {
          return match.attachRotation;
        }
      }
    }
    return null;
  }

  attributeOffsetFor(...targets) {
    const styles = this.activeAttributeStyles().filter((style) => style.attachOffset);
    for (const target of targets) {
      if (!target) {
        continue;
      }
      const match = styles.find((style) => style.target === target);
      if (match) {
        return match.attachOffset;
      }
    }
    return null;
  }

  // The metadata record actually supplying this part's current offset.
  metadataRecordFor(optionCode, stepKey, fallbackRecordName) {
    const styles = this.activeAttributeStyles().filter((style) => style.attachOffset);
    for (const target of [optionCode, stepKey]) {
      if (!target) {
        continue;
      }
      const match = styles.find((style) => style.target === target);
      if (match) {
        return match.metadataRecordName || fallbackRecordName;
      }
    }
    return fallbackRecordName;
  }

  // Which styling target a mesh belongs to.
  targetScopesOf(object) {
    let node = object;
    while (node) {
      // Both are set on the same node, and the option code is the more specific of the two.
      if (node.userData?.optionCode || node.userData?.stepKey) {
        return [node.userData.optionCode, node.userData.stepKey].filter(Boolean);
      }
      // Only reached when no option owns this mesh.
      if (node.userData?.isFrame) {
        return ["frame"];
      }
      node = node.parent;
    }
    return [];
  }

  renderedCallback() {
    this.fitAttributeChips();
    if (this.initStarted) {
      return;
    }
    this.initStarted = true;
    this.initialize();
  }

  // Warns only if the product identity never turns up.
  armIdentityTimeout() {
    if (this.identityTimer) {
      return;
    }
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    this.identityTimer = window.setTimeout(() => {
      if (!this.configStarted) {
        this.errorMessage =
          "Still waiting for the product being configured. If this persists, bind Root Product Id to S01_DataManager.rootProductId on the flow screen (or set Product Family for offline use).";
      }
    }, IDENTITY_WAIT_MS);
  }

  disconnectedCallback() {
    document.removeEventListener("click", this.dismissToolsMenu);
    document.removeEventListener("keydown", this.dismissToolsMenu);
    window.removeEventListener("resize", this.handleWindowResize);
    document.removeEventListener("scroll", this.handleAnyScroll, true);
    if (this.channelSubscription) {
      unsubscribe(this.channelSubscription);
      this.channelSubscription = null;
    }
    if (this.animationFrameId) {
      window.cancelAnimationFrame(this.animationFrameId);
    }
    this.clearHotspots();
    window.clearTimeout(this.copiedTimer);
    window.removeEventListener("pointermove", this.onPlacementMove);
    window.removeEventListener("pointerup", this.onPlacementUp);
    window.clearTimeout(this.identityTimer);
    if (this.resizeObserver) {
      this.resizeObserver.disconnect();
    }
    if (this.controls) {
      this.controls.dispose();
    }
    if (this.renderer) {
      this.renderer.dispose();
    }
  }

  async initialize() {
    try {
      // Load order matters: GLTFLoader and OrbitControls both attach onto the window.THREE global that three.min.js defines, and neither ships inside it.
      await loadScript(this, `${THREEJS}/three.min.js`);
      await loadScript(this, `${THREEJS}/GLTFLoader.js`);
      await loadScript(this, `${THREEJS}/OrbitControls.js`);
    } catch (e) {
      this.errorMessage = `Failed to load the 3D rendering library: ${this.messageFromError(e)}`;
      return;
    }

    this.setupScene();
    // The scene needs nothing from RCA, so it goes up straight away.
    this.sceneReady = true;

    if (this.presetConfigJson || this.rootProductId || this.productFamily) {
      await this.startConfiguration();
    } else {
      // Not an error yet: Data Manager outputs are empty on first render and land a moment later.
      this.armIdentityTimeout();
    }
  }

  // Loads the product's config and opens the bridge.
  async startConfiguration() {
    if (this.configStarted) {
      return;
    }
    this.configStarted = true;
    window.clearTimeout(this.identityTimer);
    // Clears the "still waiting" notice if the id arrived after the timeout fired.
    this.errorMessage = undefined;

    try {
      // A host-supplied config wins outright, since the guest showroom has it and cannot call Apex.
      let raw;
      if (this.presetConfigJson) {
        raw = this.presetConfigJson;
      } else if (this.rootProductId) {
        raw = await getViewerConfigForProduct({ productId: this.rootProductId });
      } else {
        raw = await getViewerConfig({ productFamily: this.productFamily });
      }
      this.viewerConfig = typeof raw === "string" ? JSON.parse(raw) : raw;
    } catch (e) {
      this.errorMessage = `Failed to load product configuration: ${this.messageFromError(e)}`;
      return;
    }

    if (!this.viewerConfig?.frame) {
      const named = this.viewerConfig?.productName || this.productFamily || this.rootProductId;
      this.errorMessage = `No configurator metadata found for "${named}". Author a Configurator Component record with Is Base Product ticked, whose Product Code matches this product's.`;
      return;
    }

    // Read-only stops here: no bridge is created at all, so there is no code path from this component to an RCA write.
    if (this.readOnly) {
      this.applyState(this.stateFromPresetSelection());
      return;
    }

    // The bridge read runs even when the live line list is bound.
    try {
      this.bridge = createBridge({
        useMock: this.useMockBridge,
        viewerConfig: this.viewerConfig,
        transactionId: this.transactionId,
        transactionLineId: this.transactionLineId,
        accountId: this.accountId,
        // A getter, not a value: the Data Manager fills its outputs after first render.
        getSharedContextId: () => findSharedContextId(this.nativeContextMetadata)
      });
    } catch (e) {
      this.errorMessage = this.messageFromError(e);
      return;
    }
    this.bridge.onExternalChange((state) => this.applyState(state));

    try {
      await this.bridge.getState();
      // ApplyState runs via onExternalChange above.
    } catch (e) {
      this.errorMessage = `Failed to load the current configuration: ${this.messageFromError(e)}`;
    }

    // No background polling, deliberately.
  }

  setupScene() {
    const container = this.template.querySelector(".viewer-container");
    const THREE = window.THREE;

    this.scene = new THREE.Scene();
    this.scene.background = new THREE.Color(SCENE_BACKGROUND);
    this.contentGroup = new THREE.Group();
    this.scene.add(this.contentGroup);

    const width = container.clientWidth;
    const height = container.clientHeight;
    this.camera = new THREE.PerspectiveCamera(45, width / height, 0.1, 100);
    this.camera.position.set(2, 1.5, 2.5);

    // PreserveDrawingBuffer is what makes captureSnapshot work.
    this.renderer = new THREE.WebGLRenderer({ antialias: true, preserveDrawingBuffer: true });
    this.renderer.setSize(width, height);
    this.renderer.setPixelRatio(window.devicePixelRatio || 1);
    container.appendChild(this.renderer.domElement);
    this.setupStudioLighting(THREE);
    if (this.readOnly) {
      this.preferImageTextureDecoding();
    }

    this.controls = new THREE.OrbitControls(this.camera, this.renderer.domElement);
    this.controls.enableDamping = true;
    // OrbitControls drives the turntable itself.
    this.controls.autoRotate = this.autoRotate;
    this.controls.autoRotateSpeed = AUTO_ROTATE_SPEED;

    this.resizeObserver = new ResizeObserver(() => this.handleResize());
    this.resizeObserver.observe(container);

    // On window, not the dot: a quick drag outruns the pointer and would otherwise stop dead the moment the cursor left the 15px handle.
    this.onPlacementMove = (e) => {
      this.handlePlacementMove(e);
      this.handlePanelDragMove(e);
    };
    this.onPlacementUp = () => {
      this.endPlacementDrag();
      this.handlePanelDragEnd();
    };
    window.addEventListener("pointermove", this.onPlacementMove);
    window.addEventListener("pointerup", this.onPlacementUp);

    // No click handler on the canvas.
    this.animate();
  }

  // Lights the scene like a product studio rather than a bare bulb.
  setupStudioLighting(THREE) {
    if (THREE.sRGBEncoding !== undefined) {
      this.renderer.outputEncoding = THREE.sRGBEncoding;
      // The background is a design token in sRGB; the renderer would otherwise treat it as linear and lift it.
      if (this.scene.background?.convertSRGBToLinear) {
        this.scene.background.convertSRGBToLinear();
      }
    }
    try {
      if (THREE.PMREMGenerator && THREE.BoxGeometry && THREE.MeshStandardMaterial) {
        const room = new THREE.Scene();
        const panel = (w, h, d, x, y, z, intensity) => {
          const mesh = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), new THREE.MeshStandardMaterial({ emissive: 0xffffff, emissiveIntensity: intensity, color: 0x000000 }));
          mesh.position.set(x, y, z);
          room.add(mesh);
        };
        // A neutral grey room with a bright soft ceiling and two softboxes.
        const walls = new THREE.Mesh(new THREE.BoxGeometry(20, 20, 20), new THREE.MeshStandardMaterial({ color: 0x8a8a8a, side: THREE.BackSide }));
        room.add(walls);
        panel(8, 0.2, 8, 0, 9.8, 0, 2.2);
        panel(0.2, 5, 6, -9.8, 3, 2, 1.4);
        panel(0.2, 4, 5, 9.8, 4, -3, 1.0);
        panel(6, 4, 0.2, 2, 5, 9.8, 0.8);
        room.add(new THREE.AmbientLight(0xffffff, 1));
        const pmrem = new THREE.PMREMGenerator(this.renderer);
        this.scene.environment = pmrem.fromScene(room, 0.04).texture;
        pmrem.dispose();
      }
    } catch {
      // No environment: the plain rig below still renders everything, just without sheen.
      this.scene.environment = null;
    }
    // Direct lights stay low because the environment map supplies the soft light.
    const lit = !!this.scene.environment;
    this.scene.add(new THREE.AmbientLight(0xffffff, lit ? 0.2 : 0.6));
    const key = new THREE.DirectionalLight(0xffffff, lit ? 0.85 : 0.8);
    key.position.set(3, 5, 4);
    this.scene.add(key);
    if (lit) {
      const fill = new THREE.DirectionalLight(0xffffff, 0.25);
      fill.position.set(-4, 2, -2);
      this.scene.add(fill);
    }
  }

  // Sizes the view so the model fills the canvas without spilling out of it.
  fitCameraToModel(tighten = false) {
    const THREE = window.THREE;
    if (!THREE?.Box3 || !THREE.Vector3 || !this.camera || !this.controls?.target) {
      return;
    }
    // Geometry only.
    this.contentGroup.updateMatrixWorld(true);
    const box = new THREE.Box3().setFromObject(this.contentGroup);
    if (box.isEmpty()) {
      return;
    }

    const center = box.getCenter(new THREE.Vector3());
    const size = box.getSize(new THREE.Vector3());
    const corners = [];
    if (this.autoRotate) {
      // A rotation-invariant footprint.
      const radius = Math.hypot(size.x / 2, size.z / 2);
      // Sampled ON the swept circle, not on the square around it - see CAMERA_FIT_RING_SAMPLES.
      for (let i = 0; i < CAMERA_FIT_RING_SAMPLES; i++) {
        const angle = (i / CAMERA_FIT_RING_SAMPLES) * Math.PI * 2;
        const x = center.x + Math.cos(angle) * radius;
        const z = center.z + Math.sin(angle) * radius;
        corners.push(new THREE.Vector3(x, box.min.y, z));
        corners.push(new THREE.Vector3(x, box.max.y, z));
      }
    } else {
      // Still model: fit what is actually on screen, which is up to a third tighter than the swept circle on a boxy product.
      [box.min.x, box.max.x].forEach((x) => [box.min.y, box.max.y].forEach((y) => [box.min.z, box.max.z].forEach((z) => corners.push(new THREE.Vector3(x, y, z)))));
    }

    const direction = this.cameraFramed ? this.camera.position.clone().sub(this.controls.target).normalize() : new THREE.Vector3(0.75, 0.42, 1).normalize();
    const probe = new THREE.Vector3();

    const fitsAt = (distance) => {
      this.camera.position.copy(center.clone().add(direction.clone().multiplyScalar(distance)));
      this.camera.lookAt(center);
      this.camera.updateMatrixWorld();
      return corners.every((corner) => {
        probe.copy(corner).project(this.camera);
        return Math.abs(probe.x) <= CAMERA_FIT_EDGE && Math.abs(probe.y) <= CAMERA_FIT_EDGE;
      });
    };

    const startDistance = Math.max(this.camera.position.distanceTo(center), 0.05);
    let distance = startDistance;

    if (!fitsAt(distance)) {
      for (let i = 0; i < 60 && !fitsAt(distance); i++) {
        distance *= 1.06;
      }
    } else if (tighten) {
      // Creep inward while it still fits, then step back to the last distance that did.
      for (let i = 0; i < 60; i++) {
        const closer = distance * 0.94;
        if (!fitsAt(closer)) {
          break;
        }
        distance = closer;
      }
    } else {
      // Already on screen and not the first fit - leave the camera exactly where it is.
      this.camera.position.copy(center.clone().add(direction.clone().multiplyScalar(startDistance)));
      return;
    }

    // Clip planes must cover BOTH ends of the move.
    const widest = Math.max(distance, startDistance);
    this.camera.near = Math.max(Math.min(distance, startDistance) / 100, 0.01);
    this.camera.far = widest * 10;
    this.camera.updateProjectionMatrix();

    if (!this.cameraFramed) {
      // First frame of the first render.
      fitsAt(distance);
      this.controls.target.copy(center);
      this.controls.update();
      this.cameraFramed = true;
      this.cameraGoal = null;
      return;
    }

    // Restore the camera and let the render loop ease to the new framing.
    this.camera.position.copy(this.controls.target.clone().add(direction.clone().multiplyScalar(startDistance)));
    this.cameraGoal = { distance: distance, target: center.clone() };
  }

  // Eases the camera toward the framing fitCameraToModel asked for, one frame at a time.
  stepCameraGoal() {
    const goal = this.cameraGoal;
    const THREE = window.THREE;
    if (!goal || !THREE?.Vector3 || !this.camera || !this.controls?.target) {
      return;
    }
    const target = this.controls.target;
    target.lerp(goal.target, CAMERA_EASE);

    const offset = this.camera.position.clone().sub(target);
    const current = offset.length();
    if (current < 1e-6) {
      this.cameraGoal = null;
      return;
    }
    const direction = offset.normalize();
    const next = current + (goal.distance - current) * CAMERA_EASE;
    this.camera.position.copy(target.clone().add(direction.clone().multiplyScalar(next)));

    const settled = Math.abs(next - goal.distance) <= goal.distance * CAMERA_SETTLE_RATIO && target.distanceTo(goal.target) <= goal.distance * CAMERA_SETTLE_RATIO;
    if (settled) {
      target.copy(goal.target);
      this.camera.position.copy(target.clone().add(direction.clone().multiplyScalar(goal.distance)));
      this.cameraGoal = null;
    }
  }

  handleResize() {
    const container = this.template.querySelector(".viewer-container");
    if (!container || !this.renderer || !this.camera) {
      return;
    }
    const width = container.clientWidth;
    const height = container.clientHeight;
    this.camera.aspect = width / height;
    this.camera.updateProjectionMatrix();
    this.renderer.setSize(width, height);
    // A narrower canvas narrows the field of view too, so a fit that was fine can start cropping.
    this.fitCameraToModel();
    // The header narrows with it, so fewer chips may fit.
    this.fitAttributeChips();
  }

  animate() {
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    this.animationFrameId = window.requestAnimationFrame(() => this.animate());
    // Before controls.update(), so damping and auto-rotate settle on top of this frame's step.
    this.stepCameraGoal();
    this.controls.update();
    try {
      this.updateHotspotPositions();
    } catch (e) {
      // A throw in the render loop would otherwise stop the scene dead every frame, silently.
      this.clearHotspots();
      this.errorMessage = `Hotspot labels disabled: ${this.messageFromError(e)}`;
    }
    // Per frame, since the configurator's scroll events are not reliably observable from here.
    if (!this.readOnly) {
      try {
        this.pinToViewport();
      } catch {
        this.pinned = false;
      }
    }
    this.renderer.render(this.scene, this.camera);
  }

  // Selection state -> scene (invariant 5: single response-driven render path)

  // Builds the same shape applyState receives from the bridge out of the saved configuration payload.
  stateFromPresetSelection() {
    let payload = {};
    try {
      payload = this.presetSelectionJson ? JSON.parse(this.presetSelectionJson) : {};
    } catch (e) {
      this.errorMessage = `Saved configuration could not be read: ${this.messageFromError(e)}`;
    }

    const lines = (payload.components ?? []).map((component) => ({
      optionCode: component.productCode,
      id: component.quoteLineId ?? null
    }));

    const attributeValues = {};
    const configured = payload.attributes ?? [];
    Object.entries(this.viewerConfig?.attributes ?? {}).forEach(([attributeId, attribute]) => {
      (attribute.values ?? []).forEach((known) => {
        const match = configured.find((saved) => saved.picklistValueId && saved.picklistValueId === known.picklistValueId);
        if (match) {
          // The Id, not the label: valueStyles is registered under both, and the Id is what a live session puts here.
          attributeValues[attributeId] = known.picklistValueId;
        }
      });
    });

    return {
      lines,
      attributeValues,
      productName: payload.productName ?? null,
      violations: [],
      totalAmount: null
    };
  }

  applyState(bridgeState) {
    // Refreshed from every read so a later "isSelected" message from RCA's own panel can be resolved to an option code.
    if (bridgeState?.optionCodeByRelatedComponentId) {
      this.optionCodeByRelatedComponentId = bridgeState.optionCodeByRelatedComponentId;
    }
    if (bridgeState?.attributeValues) {
      this.persistedAttributeValues = bridgeState.attributeValues;
    }
    if (bridgeState?.attributeDefaults) {
      this.defaultAttributeValues = bridgeState.attributeDefaults;
    }
    // Key[0] of any deselect this component publishes.
    if (bridgeState?.rootLineId) {
      this.rootLineId = bridgeState.rootLineId;
    }
    if (bridgeState?.productIdByOptionCode) {
      this.productIdByOptionCode = bridgeState.productIdByOptionCode;
    }
    if (bridgeState?.productName) {
      this.productName = bridgeState.productName;
    }
    this.model = parseInstance(this.viewerConfig, bridgeState);
    this.renderScene();
  }

  // Rebuilds the scene, and never rejects.
  async renderScene() {
    try {
      await this.rebuildScene();
    } catch (e) {
      this.errorMessage = `Failed to render the 3D scene: ${this.messageFromError(e)}`;
    }
  }

  async rebuildScene() {
    while (this.contentGroup.children.length > 0) {
      this.contentGroup.remove(this.contentGroup.children[0]);
    }
    // Hidden until every part is placed and styled.
    this.contentGroup.visible = false;
    try {
      await this.buildSceneContent();
    } finally {
      this.contentGroup.visible = true;
    }
    // After placement and styling so every pill tracks geometry that exists.
    this.rebuildHotspots();
    // Frames once, on the first rebuild only.
    if (!this.cameraFramed) {
      this.fitCameraToModel(true);
    }
  }

  // Loads and places the frame and every option, then applies attribute styling, into the (hidden) content group.
  async buildSceneContent() {
    const frameObject = await this.loadOrPlaceholder(
      // An attribute value may replace the frame's model outright, a structural change rather than a repaint.
      this.attributeAssetFor("frame") ?? this.model.frame?.assetUrl,
      this.frameSize(),
      FRAME_PLACEHOLDER_COLOR
    );
    // Slot mode only.
    if (this.model.mode === "slot") {
      this.makeSeeThrough(frameObject, FRAME_OPACITY);
      this.addEdgeOutline(frameObject);
    }
    // Tagged so an attribute styled with target 'frame' can find it.
    frameObject.userData.isFrame = true;
    // Kept so placement can drop parts onto its surface.
    this.frameObject = frameObject;
    this.purgeAttachedOptions(frameObject);
    this.contentGroup.add(frameObject);

    if (this.model.mode === "slot") {
      await this.placeSlotOptions();
    } else if (this.model.mode === "attach") {
      await this.placeAttachOptions(frameObject);
    }

    // Re-applied after every rebuild.
    this.applyAttributeStyling();
  }

  async placeSlotOptions() {
    // ComputeSlotStack returns one placement per step regardless of selection.
    const placements = computeSlotStack(this.model.steps);
    const selected = placements.filter((p) => p.selected);
    const unselected = placements.filter((p) => !p.selected);

    // Promise.all rather than a sequential loop.
    const objects = await Promise.all(
      selected.map((placement) => this.loadOrPlaceholder(this.attributeAssetFor(placement.optionCode, placement.stepKey) ?? placement.option.assetUrl, [0.6, 0.18, 0.6]))
    );
    selected.forEach((placement, index) => {
      const object = objects[index];
      this.makeOpaque(object);
      object.position.set(0, (placement.offsetUnits + placement.slotSize / 2) * SLOT_UNIT_HEIGHT, 0);
      object.userData.stepKey = placement.stepKey;
      // What the hotspot pill for this position names and toggles.
      object.userData.optionCode = placement.optionCode;
      this.contentGroup.add(object);
    });

    unselected.forEach((placement) => {
      const anchor = this.buildAnchor();
      anchor.position.set(0, (placement.offsetUnits + placement.slotSize / 2) * SLOT_UNIT_HEIGHT, 0);
      anchor.userData.stepKey = placement.stepKey;
      anchor.userData.optionCode = placement.optionCode;
      this.contentGroup.add(anchor);
    });
  }

  // Detaches options left on the frame by a previous rebuild.
  purgeAttachedOptions(frameObject) {
    const stale = [];
    frameObject.traverse((child) => {
      if (child.userData?.optionCode) {
        stale.push(child);
      }
    });
    stale.forEach((child) => child.parent?.remove(child));
  }

  async placeAttachOptions(frameObject) {
    // Every option gets an anchor.
    const entries = this.model.steps
      .flatMap((step) =>
        (step.options ?? []).map((option) => ({
          stepKey: step.stepKey,
          option,
          selected: !!option.selected
        }))
      )
      // Either addressing style qualifies an option for placement.
      .filter((entry) => entry.option?.attachPoint || entry.option?.attachOffset);

    const selectedEntries = entries.filter((e) => e.selected);
    const unselectedEntries = entries.filter((e) => !e.selected);

    // Placement mode needs every add-on visible and draggable, including ones not on the configuration.
    const ghostEntries = this.placementActive ? unselectedEntries : [];
    const ghosts = await Promise.all(
      ghostEntries.map((entry) => this.loadOrPlaceholder(this.attributeAssetFor(entry.option.optionCode, entry.stepKey) ?? entry.option.assetUrl, [0.3, 0.3, 0.3]))
    );

    const objects = await Promise.all(
      selectedEntries.map((entry) =>
        this.loadOrPlaceholder(
          // An attribute may substitute a different model for this component.
          this.attributeAssetFor(entry.option.optionCode, entry.stepKey) ?? entry.option.assetUrl,
          [0.3, 0.3, 0.3]
        )
      )
    );

    // Two ways to say where an option goes, in priority order.
    const THREE = window.THREE;
    // UpdateMatrixWorld first: Box3.setFromObject reads each descendant's matrixWorld, and a freshly loaded GLB has never had one computed.
    frameObject.updateMatrixWorld(true);

    // Two ways to say where an option goes, in priority order.
    const placeAt = (entry, object) => {
      object.userData.stepKey = entry.stepKey;
      object.userData.optionCode = entry.option.optionCode;

      const attachNode = entry.option.attachPoint ? frameObject.getObjectByName(entry.option.attachPoint) : null;
      if (attachNode) {
        attachNode.add(object);
        return;
      }

      // A base-product variant's own position for this part wins over the part's default.
      const offset = this.attributeOffsetFor(entry.option.optionCode, entry.stepKey) ?? entry.option.attachOffset;
      if (offset) {
        object.position.set(0, 0, 0);
        // Rotate first, because rotation changes the bounding box the base centre is measured from.
        const rotation = this.attributeRotationFor(entry.option.optionCode, entry.stepKey) ?? entry.option.attachRotation;
        const toRadians = (deg) => ((deg ?? 0) * Math.PI) / 180;
        object.rotation.set(toRadians(rotation?.x), toRadians(rotation?.y), toRadians(rotation?.z));
        object.updateMatrixWorld(true);
        // Where this model's base centre sits relative to its origin.
        const objectBox = new THREE.Box3().setFromObject(object);
        const correction = objectBox.isEmpty()
          ? { x: 0, y: 0, z: 0 }
          : {
              x: (objectBox.min.x + objectBox.max.x) / 2,
              y: objectBox.min.y,
              z: (objectBox.min.z + objectBox.max.z) / 2
            };
        object.position.set((offset.x ?? 0) - correction.x, (offset.y ?? 0) - correction.y, (offset.z ?? 0) - correction.z);
        // Kept so a drag can turn a scene position back into an authorable offset.
        object.userData.baseCentre = correction;
        frameObject.add(object);
        return;
      }

      // Neither resolved.
      object.position.set(0, 0.5, 0);
      this.contentGroup.add(object);
    };

    selectedEntries.forEach((entry, index) => {
      // It may have been a ghost a moment ago, and the object is shared.
      this.makeOpaque(objects[index]);
      placeAt(entry, objects[index]);
    });
    if (this.placementActive) {
      ghostEntries.forEach((entry, index) => {
        this.makeSeeThrough(ghosts[index], GHOST_OPACITY);
        placeAt(entry, ghosts[index]);
      });
    } else {
      unselectedEntries.forEach((entry) => placeAt(entry, this.buildAnchor()));
    }
  }

  frameSize() {
    return this.model.mode === "slot" ? [0.8, 1.6, 0.8] : [1.0, 0.05, 0.6];
  }

  // Rewrites a metadata /resource/ path for whatever context the viewer is running in.
  // The URLs a metadata /resource/ path might live at, best-first for the current host.
  assetUrlCandidates(rawAssetUrl) {
    if (typeof rawAssetUrl !== "string" || !rawAssetUrl.startsWith("/resource/")) {
      return [rawAssetUrl];
    }
    const [, sitePrefix] = window.location.pathname.split("/");
    const siteForm = sitePrefix ? `/${sitePrefix}/sfsites/c${rawAssetUrl}` : null;
    const marker = THREEJS.lastIndexOf("/resource/");
    const threejsForm = marker > 0 ? THREEJS.substring(0, marker) + rawAssetUrl : null;

    // Read-only means an Experience site, where the site form works.
    const ordered = this.readOnly ? [siteForm, threejsForm, rawAssetUrl] : [rawAssetUrl, threejsForm, siteForm];
    return [...new Set(ordered.filter(Boolean))];
  }

  async loadOrPlaceholder(rawAssetUrl, placeholderSize, placeholderColor) {
    if (!rawAssetUrl) {
      return this.buildPlaceholder(placeholderSize, placeholderColor);
    }
    // Keyed on the authored URL.
    if (!this.assetCache.has(rawAssetUrl)) {
      this.assetCache.set(rawAssetUrl, this.loadGlb(rawAssetUrl, placeholderSize, placeholderColor));
    }
    return this.assetCache.get(rawAssetUrl);
  }

  async loadGlb(rawAssetUrl, placeholderSize, placeholderColor) {
    for (const candidate of this.assetUrlCandidates(rawAssetUrl)) {
      // Sequential is the point: each candidate is a fallback for the one before.
      // eslint-disable-next-line no-await-in-loop
      const scene = await this.tryLoadGlb(candidate);
      if (scene) {
        return scene;
      }
    }
    // Every candidate failed: the asset is genuinely missing or malformed.
    return this.buildPlaceholder(placeholderSize, placeholderColor);
  }

  // Resolves the loaded scene, or null so the caller can try the next candidate URL.
  tryLoadGlb(assetUrl) {
    const THREE = window.THREE;
    return new Promise((resolve) => {
      // Lightning Web Security rejects a disallowed URL by throwing from the request itself.
      try {
        new THREE.GLTFLoader().load(
          assetUrl,
          (gltf) => resolve(prepareLoadedModel(gltf.scene)),
          undefined,
          () => resolve(null)
        );
      } catch {
        resolve(null);
      }
    });
  }

  // Makes GLTFLoader decode embedded textures through an <img> instead of createImageBitmap.
  preferImageTextureDecoding() {
    try {
      if (typeof window.createImageBitmap === "function") {
        window.createImageBitmap = undefined;
      }
    } catch {
      // Sandbox refused; nothing to do.
    }
  }

  buildPlaceholder(size, color) {
    const THREE = window.THREE;
    const geometry = new THREE.BoxGeometry(...size);
    const material = new THREE.MeshStandardMaterial({
      color: color ?? PLACEHOLDER_COLOR
    });
    return new THREE.Mesh(geometry, material);
  }

  // Makes every mesh in a loaded object partially transparent, recording what it overwrote.
  makeSeeThrough(object3D, opacity) {
    this.eachMaterial(object3D, (material) => {
      if (!material.userData.originalOpacity) {
        material.userData.originalOpacity = {
          transparent: material.transparent,
          opacity: material.opacity,
          depthWrite: material.depthWrite
        };
      }
      material.transparent = true;
      material.opacity = opacity;
      material.depthWrite = false;
    });
  }

  // Undoes makeSeeThrough, restoring exactly what the asset was authored with.
  makeOpaque(object3D) {
    this.eachMaterial(object3D, (material) => {
      const original = material.userData.originalOpacity;
      if (!original) {
        return;
      }
      material.transparent = original.transparent;
      material.opacity = original.opacity;
      material.depthWrite = original.depthWrite;
    });
  }

  eachMaterial(object3D, apply) {
    object3D.traverse((child) => {
      if (!child.isMesh || !child.material) {
        return;
      }
      const materials = Array.isArray(child.material) ? child.material : [child.material];
      materials.forEach(apply);
    });
  }

  // Draws black outlines along a mesh's hard edges.
  addEdgeOutline(object3D) {
    const THREE = window.THREE;
    if (!THREE.EdgesGeometry || !THREE.LineSegments) {
      return;
    }
    const targets = [];
    object3D.traverse((child) => {
      // HasEdgeOutline matters because assetCache shares GLBs across rebuilds.
      if (child.isMesh && child.geometry && !child.userData.isEdgeOutline && !child.userData.hasEdgeOutline) {
        targets.push(child);
      }
    });
    targets.forEach((mesh) => {
      // EdgesGeometry can throw on a geometry it cannot derive edges from.
      try {
        const edges = new THREE.LineSegments(new THREE.EdgesGeometry(mesh.geometry), new THREE.LineBasicMaterial({ color: EDGE_LINE_COLOR }));
        edges.userData.isEdgeOutline = true;
        // Not a click target: raycasting resolves a step from userData.stepKey walking up the parent chain, and an outline must never be what answers that.
        edges.raycast = () => {};
        mesh.add(edges);
        mesh.userData.hasEdgeOutline = true;
      } catch {
        // Leave this mesh un-outlined.
      }
    });
  }

  // An empty, non-rendering node marking where an unselected component would sit.
  buildAnchor() {
    return new window.THREE.Group();
  }

  // Hotspot pills

  // Rebuilds one labelled pill per component position in the scene.
  rebuildHotspots() {
    const layer = this.template.querySelector(".hotspot-layer");
    if (!layer) {
      return;
    }
    this.clearHotspots();

    const optionByCode = new Map();
    (this.model.steps ?? []).forEach((step) => (step.options ?? []).forEach((option) => optionByCode.set(option.optionCode, option)));

    this.hotspotTargets().forEach((object) => {
      const option = optionByCode.get(object.userData.optionCode);
      if (!option) {
        return;
      }
      const label = option.label || option.optionCode;

      const element = document.createElement("button");
      element.type = "button";
      element.className = option.selected ? HOTSPOT_SELECTED_CLASS : HOTSPOT_AVAILABLE_CLASS;
      element.style.cssText = HOTSPOT_BASE_STYLE;
      // Always present for assistive tech, which cannot hover to reveal the visible label.
      element.setAttribute("aria-label", label);
      element.setAttribute("aria-pressed", String(!!option.selected));
      element.disabled = !!this.isApiInProgress;

      // Authored in Configurator_Asset__mdt; the option code is a last resort, never a nicer name invented here (invariant 3).
      const text = document.createElement("span");
      text.textContent = label;
      text.style.pointerEvents = "none";
      element.appendChild(text);

      // Which record actually decided where this part sits: the base option, or an active style overriding it.
      const metadataRecordName = this.metadataRecordFor(option.optionCode, object.userData.stepKey, option.metadataRecordName || null);

      const entry = {
        element,
        text,
        object,
        optionCode: option.optionCode,
        label,
        metadataRecordName,
        // Whether an attribute value - not the base option - is the record currently in force.
        metadataRecordIsOverride: metadataRecordName !== (option.metadataRecordName || null),
        selected: !!option.selected,
        expanded: false
      };
      const expand = (expanded) => this.setHotspotExpanded(entry, expanded);
      // Explicit listeners rather than a :hover rule.
      element.addEventListener("mouseenter", () => expand(true));
      element.addEventListener("mouseleave", () => expand(false));
      element.addEventListener("focus", () => expand(true));
      element.addEventListener("blur", () => expand(false));
      element.addEventListener("click", (event) => this.handleHotspotClick(event, option.optionCode));
      if (this.placementActive) {
        // Expanded while dragging, so the label naming what is being moved stays visible.
        element.style.cursor = "move";
        element.addEventListener("pointerdown", (event) => {
          this.setHotspotExpanded(entry, true);
          this.beginPlacementDrag(event, entry, option.optionCode);
        });
      }
      this.setHotspotExpanded(entry, false);

      layer.appendChild(element);
      this.hotspotEntries.push(entry);
    });

    this.prepareHotspotOcclusion();
    // A rebuild replaces the layer's contents.
    this.applyHotspotVisibility();
    // Place them before the next frame, so they never flash at the top-left corner first.
    this.updateHotspotPositions();
  }

  // Caches what the per-frame occlusion test needs.
  prepareHotspotOcclusion() {
    const meshes = [];
    const bodyMeshes = [];
    this.contentGroup.traverse((object) => {
      // See-through geometry, such as a slot-mode frame, hides nothing.
      if (object.isMesh && object.geometry && !(object.material?.transparent && object.material.opacity < 0.5)) {
        meshes.push(object);
        if (!this.ownerOptionCode(object)) {
          bodyMeshes.push(object);
        }
      }
    });
    // Only the add-ons are ray-tested per frame.
    this.hotspotOcclusionMeshes = meshes.filter((mesh) => !bodyMeshes.includes(mesh));
    const bodyBox = this.frameObject ? this.frameBodyBox(this.frameObject) : null;
    const hasBody = !!bodyBox && !bodyBox.isEmpty();
    // The body itself occludes as its box.
    this.hotspotBodyBox = hasBody ? bodyBox : null;
    this.hotspotBodyDepthMin = hasBody
      ? Math.max(HOTSPOT_OCCLUSION_TOLERANCE, HOTSPOT_BODY_ENTRY_FRACTION * Math.min(bodyBox.max.x - bodyBox.min.x, bodyBox.max.y - bodyBox.min.y, bodyBox.max.z - bodyBox.min.z))
      : 0;
    if (!this.hotspotInteriorCache) {
      this.hotspotInteriorCache = new Map();
    }
    this.hotspotEntries.forEach((entry) => {
      const own = new Set();
      entry.object.traverse((object) => {
        if (object.isMesh) {
          own.add(object);
        }
      });
      entry.ownMeshes = own;
      const anchor = this.partBaseCentre(entry.object);
      // Six rays against the whole body per dot.
      const cacheKey = `${this.frameObject?.uuid ?? ""}|${entry.optionCode}|${anchor.x.toFixed(3)},${anchor.y.toFixed(3)},${anchor.z.toFixed(3)}`;
      if (!this.hotspotInteriorCache.has(cacheKey)) {
        this.hotspotInteriorCache.set(cacheKey, hasBody && this.isEnclosed(anchor, bodyMeshes));
      }
      entry.interior = this.hotspotInteriorCache.get(cacheKey);
      // The dot sits where the part meets the body.
      if (hasBody && !entry.interior) {
        bodyBox.clampPoint(anchor, anchor);
      }
      entry.anchor = anchor;
      entry.normal = hasBody && !entry.interior ? this.mountingFaceNormal(bodyBox, anchor) : null;
      entry.occluded = false;
    });
    this.hotspotOcclusionCamera = null;
  }

  // The option code of the part a mesh belongs to, or null for the base product's own geometry.
  ownerOptionCode(object) {
    for (let node = object; node && node !== this.contentGroup; node = node.parent) {
      if (node.userData?.optionCode) {
        return node.userData.optionCode;
      }
    }
    return null;
  }

  // Whether a point sits inside the body, such as a drawer insert's mounting point: body geometry in every axis direction.
  isEnclosed(point, bodyMeshes) {
    const THREE = window.THREE;
    if (!bodyMeshes.length) {
      return false;
    }
    if (!this.hotspotRaycaster) {
      this.hotspotRaycaster = new THREE.Raycaster();
    }
    const raycaster = this.hotspotRaycaster;
    raycaster.near = 0;
    raycaster.far = HOTSPOT_ENCLOSURE_REACH;
    const directions = [
      new THREE.Vector3(1, 0, 0),
      new THREE.Vector3(-1, 0, 0),
      new THREE.Vector3(0, 1, 0),
      new THREE.Vector3(0, -1, 0),
      new THREE.Vector3(0, 0, 1),
      new THREE.Vector3(0, 0, -1)
    ];
    return directions.every((direction) => {
      raycaster.set(point, direction);
      return raycaster.intersectObjects(bodyMeshes, false).length > 0;
    });
  }

  // The world-space centre of a part's footprint at its underside.
  partBaseCentre(object) {
    const THREE = window.THREE;
    const box = new THREE.Box3().setFromObject(object);
    if (box.isEmpty()) {
      return object.getWorldPosition(new THREE.Vector3());
    }
    return new THREE.Vector3((box.min.x + box.max.x) / 2, box.min.y, (box.min.z + box.max.z) / 2);
  }

  // Where a hotspot is drawn: the cached mounting point in normal use, the live object while arranging so a dragged part keeps its label.
  hotspotAnchor(entry, target) {
    if (!this.placementActive && entry.anchor) {
      return target.copy(entry.anchor);
    }
    return entry.object.getWorldPosition(target);
  }

  // The outward normal of the body face an anchor sits on, taken as the nearest face of the body's box.
  mountingFaceNormal(box, point) {
    const THREE = window.THREE;
    const faces = [
      [new THREE.Vector3(-1, 0, 0), Math.abs(point.x - box.min.x)],
      [new THREE.Vector3(1, 0, 0), Math.abs(point.x - box.max.x)],
      [new THREE.Vector3(0, -1, 0), Math.abs(point.y - box.min.y)],
      [new THREE.Vector3(0, 1, 0), Math.abs(point.y - box.max.y)],
      [new THREE.Vector3(0, 0, -1), Math.abs(point.z - box.min.z)],
      [new THREE.Vector3(0, 0, 1), Math.abs(point.z - box.max.z)]
    ];
    let nearest = null;
    faces.forEach(([normal, gap]) => {
      if (gap <= HOTSPOT_FACE_SNAP && (!nearest || gap < nearest.gap)) {
        nearest = { normal, gap };
      }
    });
    return nearest ? nearest.normal : null;
  }

  // The base product's own bounding box in world space, leaving out any option attached beneath it.
  frameBodyBox(frame) {
    const THREE = window.THREE;
    const box = new THREE.Box3();
    const visit = (object) => {
      if (object !== frame && object.userData?.optionCode) {
        return;
      }
      if (object.isMesh && object.geometry) {
        box.expandByObject(object);
      }
      object.children.forEach(visit);
    };
    visit(frame);
    return box;
  }

  // Hides a hotspot whose mounting point is behind the model or on a face turned away from the camera.
  updateHotspotOcclusion() {
    const THREE = window.THREE;
    // The body alone is enough to hide dots (its box and faces).
    if (this.placementActive || (!this.hotspotOcclusionMeshes?.length && !this.hotspotBodyBox)) {
      this.hotspotEntries.forEach((entry) => (entry.occluded = false));
      this.hotspotOcclusionCamera = null;
      return;
    }
    const cameraPosition = this.camera.getWorldPosition(new THREE.Vector3());
    const cameraQuaternion = this.camera.getWorldQuaternion(new THREE.Quaternion());
    const last = this.hotspotOcclusionCamera;
    if (last && last.position.equals(cameraPosition) && last.quaternion.equals(cameraQuaternion)) {
      return;
    }
    // Throttled, not skipped: nothing is stored while waiting.
    const now = Date.now();
    if (last && now - last.at < HOTSPOT_OCCLUSION_INTERVAL_MS) {
      return;
    }
    this.hotspotOcclusionCamera = { position: cameraPosition, quaternion: cameraQuaternion, at: now };
    if (!this.hotspotRaycaster) {
      this.hotspotRaycaster = new THREE.Raycaster();
    }
    const raycaster = this.hotspotRaycaster;
    const anchor = new THREE.Vector3();
    const direction = new THREE.Vector3();
    const boxHit = new THREE.Vector3();
    this.hotspotEntries.forEach((entry) => {
      if (entry.interior) {
        entry.occluded = false;
        return;
      }
      this.hotspotAnchor(entry, anchor);
      direction.subVectors(anchor, cameraPosition);
      const distance = direction.length();
      if (distance <= HOTSPOT_OCCLUSION_TOLERANCE) {
        entry.occluded = false;
        return;
      }
      direction.divideScalar(distance);
      // A face turned away from or edge-on to the camera hides its dot, as a sticker on that face would be.
      if (entry.normal && -entry.normal.dot(direction) < HOTSPOT_FACING_MIN) {
        entry.occluded = true;
        return;
      }
      raycaster.set(cameraPosition, direction);
      raycaster.near = 0;
      raycaster.far = distance - HOTSPOT_OCCLUSION_TOLERANCE;
      // The body as a box: entering it well before the anchor means the anchor is on the far side.
      if (this.hotspotBodyBox && raycaster.ray.intersectBox(this.hotspotBodyBox, boxHit)) {
        if (distance - boxHit.distanceTo(cameraPosition) > this.hotspotBodyDepthMin) {
          entry.occluded = true;
          return;
        }
      }
      const hits = this.hotspotOcclusionMeshes?.length ? raycaster.intersectObjects(this.hotspotOcclusionMeshes, false) : [];
      entry.occluded = hits.some((hit) => !entry.ownMeshes?.has(hit.object));
    });
  }

  // Starts dragging an add-on by its dot.
  beginPlacementDrag(event, entry, optionCode) {
    if (!this.placementActive) {
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    const THREE = window.THREE;
    const object = entry.object;
    object.updateMatrixWorld(true);

    // Which plane the pointer drags along has to follow the camera.
    const viewDir = this.camera.getWorldDirection(new THREE.Vector3());
    const looksDown = Math.abs(viewDir.y) > PLAN_VIEW_MIN_TILT;
    const anchor = object.getWorldPosition(new THREE.Vector3());

    const drag = {
      optionCode,
      object,
      // Looking down: slide across the ground, height taken from whatever is underneath.
      planar: looksDown,
      plane: looksDown ? new THREE.Plane(new THREE.Vector3(0, 1, 0), -anchor.y) : new THREE.Plane().setFromNormalAndCoplanarPoint(viewDir.clone().negate(), anchor),
      pointerId: event.pointerId,
      startY: object.position.y,
      startClientY: event.clientY,
      startClientX: event.clientX,
      startRotationY: object.rotation.y,
      // Every other mesh is a landing surface.
      targets: this.dropTargets(object),
      hit: new THREE.Vector3()
    };
    const frameBox = new THREE.Box3().setFromObject(this.frameObject ?? object);

    // A hard leash, generous enough to place things beside and above the base and tight enough that the part is always still on screen.
    const size = frameBox.getSize(new THREE.Vector3());
    const margin = Math.max(size.x, size.y, size.z) * DRAG_LEASH;
    drag.limits = {
      min: new THREE.Vector3(frameBox.min.x - margin, frameBox.min.y - margin, frameBox.min.z - margin),
      max: new THREE.Vector3(frameBox.max.x + margin, frameBox.max.y + margin, frameBox.max.z + margin)
    };
    // Grab the offset between the pointer's first plane hit and the object.
    const first = this.planePoint(event, drag);
    drag.grab = first ? new THREE.Vector3().subVectors(object.position, first) : new THREE.Vector3();

    this.drag = drag;
    this.controls.enabled = false; // or the orbit fights the drag
    entry.element.setPointerCapture?.(event.pointerId);
  }

  // Every mesh a dragged part may land on: the base product and the other add-ons.
  dropTargets(dragged) {
    const meshes = [];
    const root = this.contentGroup;
    if (!root) {
      return meshes;
    }
    root.traverse((child) => {
      if (!child.isMesh) {
        return;
      }
      for (let node = child; node; node = node.parent) {
        if (node === dragged) {
          return;
        }
      }
      meshes.push(child);
    });
    return meshes;
  }

  // Where the pointer is pointing, on real geometry: the whole placement model in one method.
  surfaceDropPoint(event, drag) {
    const THREE = window.THREE;
    if (!drag.targets?.length) {
      return null;
    }
    const rect = this.renderer.domElement.getBoundingClientRect();
    const ndc = new THREE.Vector2(((event.clientX - rect.left) / rect.width) * 2 - 1, -((event.clientY - rect.top) / rect.height) * 2 + 1);
    const raycaster = new THREE.Raycaster();
    raycaster.setFromCamera(ndc, this.camera);
    const hits = raycaster.intersectObjects(drag.targets, false);
    if (!hits.length) {
      return null;
    }
    for (const hit of hits) {
      if (!hit.face) {
        continue;
      }
      const normal = hit.face.normal.clone().transformDirection(hit.object.matrixWorld);
      if (normal.y > SURFACE_UP_MIN) {
        return hit.point.clone();
      }
    }
    return hits[0].point.clone();
  }

  // Looks straight down one axis.
  handleViewPreset(event) {
    const THREE = window.THREE;
    const directions = {
      top: [0, 1, 0.0001],
      front: [0, 0.05, 1],
      side: [1, 0.05, 0],
      corner: [0.75, 0.42, 1]
    };
    const chosen = directions[event.currentTarget.dataset.view];
    if (!chosen || !this.camera || !this.controls?.target) {
      return;
    }
    this.autoRotate = false; // a spinning model defeats the purpose of a fixed view
    this.controls.autoRotate = false;
    const distance = this.camera.position.distanceTo(this.controls.target);
    this.camera.position.copy(this.controls.target.clone().add(new THREE.Vector3(...chosen).normalize().multiplyScalar(distance)));
    this.camera.lookAt(this.controls.target);
    this.controls.update();
    // Tighten: a preset is an explicit request to re-frame, so it may zoom IN as well as out.
    this.fitCameraToModel(true);
  }

  // Where the pointer meets the drag plane, in scene coordinates.
  planePoint(event, drag) {
    const THREE = window.THREE;
    const rect = this.renderer.domElement.getBoundingClientRect();
    const ndc = new THREE.Vector2(((event.clientX - rect.left) / rect.width) * 2 - 1, -((event.clientY - rect.top) / rect.height) * 2 + 1);
    const raycaster = new THREE.Raycaster();
    raycaster.setFromCamera(ndc, this.camera);
    return raycaster.ray.intersectPlane(drag.plane, drag.hit) ? drag.hit.clone() : null;
  }

  handlePlacementMove(event) {
    const drag = this.drag;
    if (!drag) {
      return;
    }
    if (event.altKey) {
      // Turn about the vertical axis - the useful one for furniture.
      const perPixel = 0.6;
      drag.object.rotation.y = drag.startRotationY + (event.clientX - drag.startClientX) * ((perPixel * Math.PI) / 180);
      drag.object.updateMatrixWorld(true);
    } else if (event.shiftKey) {
      // Vertical: pixels of pointer travel mapped to scene height, so up on screen is up.
      const perPixel = this.camera.position.distanceTo(this.controls.target) / 600;
      drag.object.position.y = drag.startY + (drag.startClientY - event.clientY) * perPixel;
    } else {
      // The part's base centre goes to the hit point, which is why it sits on the surface rather than intersecting it.
      const point = this.surfaceDropPoint(event, drag);
      if (point) {
        const base = drag.object.userData.baseCentre ?? { x: 0, y: 0, z: 0 };
        drag.object.position.set(point.x - base.x, point.y - base.y, point.z - base.z);
      } else {
        // Pointing at empty space.
        const fallback = this.planePoint(event, drag);
        if (!fallback) {
          return;
        }
        drag.object.position.set(fallback.x + drag.grab.x, fallback.y + drag.grab.y, fallback.z + drag.grab.z);
      }
    }
    this.leashToBounds(drag);
    this.reportPlacement();
  }

  // Keeps a dragged part within reach, whatever else goes wrong.
  leashToBounds(drag) {
    if (!drag.limits) {
      return;
    }
    const p = drag.object.position;
    p.x = Math.min(Math.max(p.x, drag.limits.min.x), drag.limits.max.x);
    p.y = Math.min(Math.max(p.y, drag.limits.min.y), drag.limits.max.y);
    p.z = Math.min(Math.max(p.z, drag.limits.min.z), drag.limits.max.z);
  }

  endPlacementDrag() {
    if (!this.drag) {
      return;
    }
    this.drag = null;
    this.controls.enabled = true;
  }

  // Turns the dragged object's position back into the value to author.
  reportPlacement() {
    this.refreshPlacementList();
  }

  // Turns an object's live transform back into the values to author.
  describePlacement(entry) {
    const base = entry.object.userData.baseCentre ?? { x: 0, y: 0, z: 0 };
    const round = (v) => Math.round(v * 1000) / 1000;
    const degrees = Math.round((entry.object.rotation.y * 180) / Math.PI);
    return {
      optionCode: entry.optionCode,
      label: entry.label ?? entry.optionCode,
      offset: [round(entry.object.position.x + base.x), round(entry.object.position.y + base.y), round(entry.object.position.z + base.z)].join(","),
      // Only worth authoring when it is actually turned.
      rotation: degrees ? `0,${degrees},0` : ""
    };
  }

  // Every part's current transform, snapshotted into a field.
  refreshPlacementList() {
    this.placementList = this.hotspotEntries.map((entry) => {
      const row = this.describePlacement({
        optionCode: entry.optionCode,
        label: entry.label,
        object: entry.object
      });
      row.copyLabel = this.copiedKey === entry.optionCode ? "Copied" : "Copy";
      // What the (?) hover explains.
      if (!entry.metadataRecordName) {
        row.metadataHelp = "Record name unavailable - this option has no Configurator Asset record yet.";
      } else if (entry.metadataRecordIsOverride) {
        row.metadataHelp = `Configurator Asset → ${entry.metadataRecordName} (active attribute override)  ·  Fields: Position__c, Rotation__c`;
      } else {
        row.metadataHelp = `Configurator Asset → ${entry.metadataRecordName}  ·  Fields: Position__c, Rotation__c`;
      }
      return row;
    });
  }

  // Switches between authoring positions and normal use, rebuilding the scene.
  handleTogglePlacement() {
    this.toolsMenuOpen = false;
    this.placementActive = !this.placementActive;
    if (!this.placementActive) {
      this.placementPanelOpen = false;
      this.endPlacementDrag();
    }
    this.renderScene();
  }

  get placementToggleLabel() {
    return this.placementActive ? "Done" : "Arrange";
  }

  handleTogglePlacementPanel() {
    this.placementPanelOpen = !this.placementPanelOpen;
    if (this.placementPanelOpen) {
      this.refreshPlacementList();
      this.anchorPanelToViewer();
    }
  }

  // Opens the panel over the viewer, wherever the viewer happens to be on the page.
  anchorPanelToViewer() {
    const stage = this.template.querySelector(".viewer-stage");
    if (!stage) {
      return;
    }
    const rect = stage.getBoundingClientRect();
    this.panelBase = {
      x: Math.max(8, rect.right - PANEL_WIDTH - 8),
      y: Math.max(8, rect.top + 8)
    };
    // A fresh anchor supersedes wherever it was last dragged.
    this.panelOffset = { x: 0, y: 0 };
  }

  get copyAllLabel() {
    return this.copiedKey === "all" ? "Copied" : "Copy all";
  }

  // Placement panel dragging

  handlePanelDragStart(event) {
    // Only the header is a handle, so the buttons inside it still work.
    if (event.target.closest("button")) {
      return;
    }
    event.preventDefault();
    this.panelDrag = {
      startX: event.clientX,
      startY: event.clientY,
      originX: this.panelOffset.x,
      originY: this.panelOffset.y
    };
  }

  handlePanelDragMove(event) {
    if (!this.panelDrag) {
      return;
    }
    this.panelOffset = {
      x: this.panelDrag.originX + (event.clientX - this.panelDrag.startX),
      y: this.panelDrag.originY + (event.clientY - this.panelDrag.startY)
    };
  }

  handlePanelDragEnd() {
    this.panelDrag = null;
  }

  get placementPanelStyle() {
    return [`left: ${this.panelBase.x}px`, `top: ${this.panelBase.y}px`, `transform: translate(${this.panelOffset.x}px, ${this.panelOffset.y}px)`].join(";");
  }

  handleClosePlacementPanel() {
    this.placementPanelOpen = false;
  }

  get showPlacementPanel() {
    return this.placementActive && this.placementPanelOpen;
  }

  // Copies this row's current value, computed fresh from the live 3D object rather than the placementList snapshot.
  handleCopyRow(event) {
    const optionCode = event.currentTarget.dataset.optionCode;
    const entry = this.hotspotEntries.find((row) => row.optionCode === optionCode);
    if (!entry) {
      return;
    }
    const row = this.describePlacement({
      optionCode: entry.optionCode,
      label: entry.label,
      object: entry.object
    });
    this.copyText(row.offset);
    this.confirmCopied(optionCode);
    // Refreshing here is also what makes this row's "Copied" label appear.
    this.refreshPlacementList();
  }

  // Types a value straight into the model, since the last millimetre is far easier to type than to drag.
  handlePlacementInput(event) {
    const { optionCode, field } = event.currentTarget.dataset;
    const parts = String(event.currentTarget.value)
      .split(",")
      .map((v) => Number(v.trim()));
    if (parts.length !== 3 || parts.some((v) => !Number.isFinite(v))) {
      return;
    }
    const entry = this.hotspotEntries.find((row) => row.optionCode === optionCode);
    if (!entry) {
      return;
    }
    const [x, y, z] = parts;
    if (field === "rotation") {
      const toRadians = (deg) => (deg * Math.PI) / 180;
      entry.object.rotation.set(toRadians(x), toRadians(y), toRadians(z));
    } else {
      const base = entry.object.userData.baseCentre ?? { x: 0, y: 0, z: 0 };
      entry.object.position.set(x - base.x, y - base.y, z - base.z);
    }
    entry.object.updateMatrixWorld(true);
  }

  // Re-syncs the panel's snapshot once a field is done being edited - see handlePlacementInput.
  handlePlacementBlur() {
    this.refreshPlacementList();
  }

  confirmCopied(key) {
    this.copiedKey = key;
    window.clearTimeout(this.copiedTimer);
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    this.copiedTimer = window.setTimeout(() => {
      this.copiedKey = null;
    }, COPIED_FEEDBACK_MS);
  }

  // Every row as one block, so a whole product can be authored in a single paste.
  handleCopyAll() {
    this.refreshPlacementList();
    this.confirmCopied("all");
    this.copyText(this.placementList.map((row) => [row.optionCode, row.offset, row.rotation].filter(Boolean).join("\t")).join("\n"));
  }

  copyText(value) {
    if (!value) {
      return;
    }
    // Clipboard access can be refused outright.
    navigator.clipboard?.writeText(value).catch(() => {
      this.errorMessage = "Copy blocked by the browser - select the value and copy it manually.";
    });
  }

  // Collapses a hotspot to a dot, or expands it to a labelled pill.
  setHotspotExpanded(entry, expanded) {
    entry.expanded = expanded;
    const { element, text } = entry;
    element.style.backgroundColor = entry.selected ? HOTSPOT_SELECTED_BACKGROUND : HOTSPOT_AVAILABLE_BACKGROUND;
    if (expanded) {
      element.style.width = "auto";
      element.style.height = "auto";
      element.style.padding = "0.15rem 0.55rem";
      element.style.zIndex = "2";
      text.style.display = "inline";
    } else {
      element.style.width = HOTSPOT_DOT_SIZE;
      element.style.height = HOTSPOT_DOT_SIZE;
      element.style.padding = "0";
      element.style.zIndex = "1";
      text.style.display = "none";
    }
  }

  // Every mesh carrying an option code, including options nested under an attach point, hence a traverse.
  hotspotTargets() {
    const targets = [];
    this.contentGroup.traverse((object) => {
      if (object.userData?.optionCode) {
        targets.push(object);
      }
    });
    return targets;
  }

  // Projects each pill's mesh from world space to canvas pixels.
  updateHotspotPositions() {
    // Nothing to project while the layer is hidden, and this runs every frame.
    if (!this.hotspotsVisible || !this.hotspotEntries.length || !this.camera || !this.renderer) {
      return;
    }
    const canvas = this.renderer.domElement;
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    if (!width || !height) {
      return;
    }
    this.updateHotspotOcclusion();
    const position = new window.THREE.Vector3();
    this.hotspotEntries.forEach((entry) => {
      this.hotspotAnchor(entry, position);
      position.project(this.camera);
      if (!Number.isFinite(position.x) || !Number.isFinite(position.y)) {
        // Nothing sensible to point at.
        entry.element.style.opacity = "0";
        entry.element.style.pointerEvents = "none";
        return;
      }
      // Z > 1 means the anchor is behind the camera, where the projection flips and the pill would otherwise appear mirrored on the wrong side of the screen.
      const hidden = position.z > 1 || entry.occluded;
      // Written only on change: every style write here crosses the Lightning Web Security boundary, and 21 dots at 60fps add up.
      const transform = `translate(-50%, -50%) translate(${((position.x * 0.5 + 0.5) * width).toFixed(1)}px, ${((-position.y * 0.5 + 0.5) * height).toFixed(1)}px)`;
      if (entry.lastTransform !== transform) {
        entry.element.style.transform = transform;
        entry.lastTransform = transform;
      }
      if (entry.lastHidden !== hidden) {
        entry.element.style.opacity = hidden ? "0" : "1";
        entry.element.style.pointerEvents = hidden ? "none" : "auto";
        entry.lastHidden = hidden;
      }
    });
  }

  clearHotspots() {
    this.hotspotEntries.forEach((entry) => entry.element.remove());
    this.hotspotEntries = [];
  }

  // Toggling one component from its pill.
  handleHotspotClick(event, optionCode) {
    if (this.placementActive) {
      // In authoring mode the dot is a drag handle, not a selector - a stray click must not change what is on the quote.
      event.preventDefault();
      event.stopPropagation();
      return;
    }
    // The pill sits over the canvas.
    event.stopPropagation();
    event.preventDefault();
    try {
      if (this.isApiInProgress) {
        return;
      }
      this.toggleOption(optionCode);
    } catch (e) {
      // A click that throws must not look like a click that was correctly inert.
      this.errorMessage = this.messageFromError(e);
    }
  }

  toggleOption(optionCode) {
    // Belt and braces alongside hiding the controls.
    if (this.readOnly) {
      return;
    }
    const step = (this.model.steps ?? []).find((s) => (s.options ?? []).some((o) => o.optionCode === optionCode));
    const option = step?.options.find((o) => o.optionCode === optionCode);
    if (!option) {
      return;
    }
    const selected = !option.selected;
    if (this.useMockBridge) {
      this.applyOptionChange(step.stepKey, optionCode, selected);
      return;
    }
    this.publishOptionChange(optionCode, selected);
  }

  // Asks RCA to select or deselect one component on its own configurator channel.
  // Deliberately not serialised.
  async publishOptionChange(optionCode, selected) {
    try {
      // RCA is scoped to one component right now.
      if (this.drilledIntoLineId) {
        this.errorMessage = "Finish with this component first - use Save or Cancel above to return to the full product, then change components in 3D.";
        return;
      }
      let change = this.selectionChange(optionCode, selected);
      if (!change && !selected) {
        // RCA mints the component's line id on select and never publishes it.
        change = await this.awaitDeselectChange(optionCode);
      }
      if (!change) {
        // Never publish a partial or guessed payload.
        this.errorMessage = this.describeUnbuildableChange(optionCode);
        return;
      }
      this.errorMessage = undefined;
      publish(this.messageContext, CONFIGURATOR_CHANNEL, {
        action: "valueChanged",
        data: [change]
      });
    } catch (e) {
      // This runs detached from the click handler.
      this.errorMessage = this.messageFromError(e);
    }
  }

  // Polls until the deselect payload can be built, or gives up.
  awaitDeselectChange(optionCode) {
    return new Promise((resolve) => {
      let attempts = 0;
      const tick = () => {
        const change = this.selectionChange(optionCode, false);
        if (change || (attempts += 1) >= LINE_ID_WAIT_ATTEMPTS) {
          resolve(change);
          return;
        }
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        window.setTimeout(tick, LINE_ID_WAIT_INTERVAL_MS);
      };
      // eslint-disable-next-line @lwc/lwc/no-async-operation
      window.setTimeout(tick, LINE_ID_WAIT_INTERVAL_MS);
    });
  }

  // The offline equivalent of publishOptionChange - MockBridge stands in for RCA.
  async applyOptionChange(stepKey, optionCode, selected) {
    if (this.isApiInProgress) {
      return;
    }
    this.isApiInProgress = true;
    this.errorMessage = undefined;
    try {
      await this.bridge.applySelection(stepKey, optionCode, selected);
      this.dispatchEvent(new RefreshEvent());
    } catch (e) {
      this.errorMessage = this.messageFromError(e);
    } finally {
      this.isApiInProgress = false;
    }
  }

  // Names the missing input behind a dropped deselect, so a failure reports which value was absent rather than being silent.
  describeUnbuildableChange(optionCode) {
    return `Can't clear "${optionCode}" from the model here - untick it in RCA's option list.`;
  }

  // One entry in a valueChanged payload, in the shape RCA's own panel publishes.
  selectionChange(optionCode, selected) {
    const relatedComponentId = this.relatedComponentIdFor(optionCode);
    if (!relatedComponentId) {
      return null;
    }
    const change = {
      field: "isSelected",
      productRelatedComponentId: relatedComponentId,
      value: selected
    };
    if (selected) {
      return change;
    }
    const key = this.lineKeyFor(optionCode);
    if (!key) {
      return null;
    }
    change.key = key;
    return change;
  }

  // The [bundleLineId, componentLineId] pair for a selected option, or null when either is unknown, as it is for a component added in this session.
  lineKeyFor(optionCode) {
    const rootLineId = this.rootLineId ?? this.sessionRootRef();
    if (!rootLineId) {
      return null;
    }
    // Live list first, read second.
    const fromLive = this.liveLineIdFor(optionCode, rootLineId);
    const fromRead = (this.model?.steps ?? []).flatMap((step) => step.options ?? []).find((option) => option.optionCode === optionCode && option.selected)?.lineId;

    // When the live list is available it is authoritative.
    if (Array.isArray(this.nativeSalesTransactionItems)) {
      return fromLive ? [rootLineId, fromLive] : null;
    }

    const lineId = fromLive ?? fromRead;
    return lineId ? [rootLineId, lineId] : null;
  }

  // The first key element when the bundle line has no saved id yet, which is the Browse Catalog path.
  sessionRootRef() {
    const id = this.transactionLineId;
    return typeof id === "string" && id.startsWith("ref_") ? id : null;
  }

  // The line id for an option, from the Data Manager's live list.
  liveLineIdFor(optionCode, rootLineId = this.rootLineId) {
    const items = this.nativeSalesTransactionItems;
    if (!Array.isArray(items)) {
      return null;
    }
    const productId = this.productIdByOptionCode?.[optionCode] ?? null;
    // Never pick a component of some other bundle on the same quote.
    const belongsToBundle = (item) => typeof item.LineItemPath !== "string" || item.LineItemPath.startsWith(`${rootLineId}/`);

    const match = items.find((item) => item && item.id && !item.Deleted && belongsToBundle(item) && ((productId && item.Product === productId) || item.ProductCode === optionCode));
    return match?.id ?? null;
  }

  // Reverses the bridge-supplied ProductRelatedComponent Id -> option code map.
  relatedComponentIdFor(optionCode) {
    const map = this.optionCodeByRelatedComponentId ?? {};
    return Object.keys(map).find((id) => map[id] === optionCode) ?? null;
  }

  // Header bar

  // Turntable on and off.
  // Dismissal for the gear menu: a click anywhere else, or Escape.
  dismissToolsMenu = (event) => {
    if (!this.toolsMenuOpen) {
      return;
    }
    if (event.type === "keydown" && event.key !== "Escape") {
      return;
    }
    this.toolsMenuOpen = false;
  };

  handleToggleToolsMenu(event) {
    event.stopPropagation();
    this.toolsMenuOpen = !this.toolsMenuOpen;
  }

  handleToggleRotation() {
    this.autoRotate = !this.autoRotate;
    if (this.controls) {
      this.controls.autoRotate = this.autoRotate;
    }
    // A still model is fitted to its own outline.
    if (this.autoRotate) {
      this.fitCameraToModel();
    }
    // Choosing an item closes the menu.
    this.toolsMenuOpen = false;
  }

  get rotateButtonLabel() {
    return this.autoRotate ? "Stop Rotation" : "Rotate";
  }

  // The canvas yields height to a short window only inside the configurator modal.
  get stageClass() {
    return this.readOnly ? "viewer-stage" : "viewer-stage viewer-stage_fit";
  }

  // Hides the hotspot layer so the model itself can be seen.
  handleToggleHotspots() {
    this.hotspotsVisible = !this.hotspotsVisible;
    this.applyHotspotVisibility();
    this.toolsMenuOpen = false;
  }

  get hotspotsToggleLabel() {
    return this.hotspotsVisible ? "Hide Hotspots" : "Show Hotspots";
  }

  // The component line RCA is currently drilled into, or null at the root.
  drilledIntoLineId = null;

  // True while RCA is configuring one component rather than the whole bundle.
  get isDrilledIn() {
    return !!this.drilledIntoLineId;
  }

  // The layer is manual DOM, so visibility is set on the element rather than via a template.
  applyHotspotVisibility() {
    const layer = this.template.querySelector(".hotspot-layer");
    if (layer) {
      layer.style.display = this.hotspotsVisible ? "" : "none";
    }
  }

  // The persisted quote line this configuration belongs to, or null when there is not one yet.
  get snapshotTargetLineId() {
    const candidate = this.rootLineId ?? this.transactionLineId;
    if (typeof candidate !== "string" || candidate.startsWith("ref_")) {
      return null;
    }
    return /^[a-zA-Z0-9]{15}([a-zA-Z0-9]{3})?$/.test(candidate) ? candidate : null;
  }

  // The current view as a base64 PNG.
  captureSnapshot() {
    if (!this.renderer || !this.scene || !this.camera) {
      return null;
    }
    // Exactly what is on screen, with no re-framing.
    this.renderer.render(this.scene, this.camera);
    return this.renderer.domElement.toDataURL("image/png");
  }

  get showSnapshotButton() {
    return !this.readOnly;
  }

  get snapshotDisabled() {
    return this.snapshotInProgress || !this.snapshotTargetLineId;
  }

  get snapshotButtonLabel() {
    if (this.snapshotInProgress) {
      return "Saving…";
    }
    return this.snapshotSavedAt ? "Update Snapshot" : "Save Snapshot";
  }

  // Explains the button, and why it is unavailable when the line does not exist yet.
  get snapshotButtonTitle() {
    return this.snapshotTargetLineId
      ? "Save this view for the quote document. Create PDF uses the last saved snapshot."
      : "Available once the quote line exists - use Save & Exit first, then reopen Configure.";
  }

  // Saves the current view for the quote document.
  async handleSaveSnapshot() {
    const quoteLineId = this.snapshotTargetLineId;
    if (!quoteLineId || this.snapshotInProgress) {
      return;
    }
    this.snapshotInProgress = true;
    try {
      const base64Png = this.captureSnapshot();
      if (!base64Png) {
        throw new Error("The 3D view is not ready yet.");
      }
      await saveConfiguration({ quoteLineId, base64Png });
      this.snapshotSavedAt = Date.now();
      this.dispatchEvent(
        new ShowToastEvent({
          title: "Snapshot saved",
          message: "Create PDF on the quote will use this view.",
          variant: "success"
        })
      );
    } catch (e) {
      this.errorMessage = `Couldn't save the snapshot: ${this.messageFromError(e)}`;
    } finally {
      this.snapshotInProgress = false;
    }
  }

  // The configured product's name, for the viewer's own header.
  get headerTitle() {
    return (
      // Resolved from rootProductId.
      this.viewerConfig?.productName || this.productName || this.viewerConfig?.frame?.label || ""
    );
  }

  // The current attribute values, one chip each.
  get attributeChips() {
    return this.allAttributeChips;
  }

  get allAttributeChips() {
    const attributes = this.viewerConfig?.attributes ?? {};
    const values = this.attributeValues;
    return Object.keys(attributes)
      .map((attributeId) => ({
        attributeId,
        text: this.displayAttributeValue(attributes[attributeId], values[attributeId])
      }))
      .filter((chip) => !!chip.text);
  }

  // Shows as many chips as fit and collapses the rest into "+N more".
  fitAttributeChips() {
    const container = this.template.querySelector(".viewer-header__chips");
    if (!container) {
      return;
    }
    const chips = Array.from(container.querySelectorAll("[data-chip]"));
    const marker = container.querySelector(".viewer-chip_more");
    if (!chips.length) {
      return;
    }

    // Measure everything laid out, then hide - a hidden element has no width to measure.
    chips.forEach((chip) => {
      chip.style.display = "";
    });
    if (marker) {
      marker.style.display = "";
    }

    const available = container.clientWidth;
    const markerWidth = marker ? marker.offsetWidth + CHIP_GAP_PX : 0;
    const widths = chips.map((chip, index) => chip.offsetWidth + (index ? CHIP_GAP_PX : 0));

    let visible = chips.length;
    let used = widths.reduce((sum, width) => sum + width, 0);
    // Drop from the end until the row fits, allowing for the marker once anything is dropped.
    while (visible > 0 && used + (visible < chips.length ? markerWidth : 0) > available) {
      visible -= 1;
      used -= widths[visible];
    }

    chips.forEach((chip, index) => {
      chip.style.display = index < visible ? "" : "none";
    });
    if (marker) {
      marker.style.display = visible < chips.length ? "" : "none";
    }
    // Only when it actually changed - assigning unconditionally in renderedCallback would re-render forever.
    if (this.visibleChipCount !== visible) {
      this.visibleChipCount = visible;
    }
  }

  get hiddenChips() {
    return this.allAttributeChips.slice(this.visibleChipCount);
  }

  get hasHiddenChips() {
    return this.hiddenChips.length > 0;
  }

  get hiddenChipLabel() {
    return `+${this.hiddenChips.length} more`;
  }

  // The collapsed values, so they are still readable on hover rather than simply lost.
  get hiddenChipTitle() {
    return this.hiddenChips.map((chip) => chip.text).join(", ");
  }

  // A stored attribute value as a reader would recognise it.
  displayAttributeValue(attribute, rawValue) {
    if (rawValue === null || rawValue === undefined || rawValue === "") {
      return null;
    }
    const match = (attribute?.values ?? []).find((entry) => entry.value === rawValue || entry.picklistValueId === rawValue);
    return match?.value ?? String(rawValue);
  }

  get hasAttributeSummary() {
    return this.attributeChips.length > 0;
  }

  // Template helpers

  get hasViolations() {
    return this.model.violations.length > 0;
  }

  messageFromError(e) {
    return e?.body?.message || e?.message || String(e);
  }
}
