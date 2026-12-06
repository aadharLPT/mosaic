// Developed by Aadhar Agarwal
// Reusable signature input that accepts a drawn, uploaded or pasted signature.

import { LightningElement, api } from "lwc";

// A signature capture surface: draw it, upload an image of it, or paste one.
const LINE_WIDTH = 2;
const STROKE_COLOR = "#181818";
// Generous - the canvas re-encode bounds the real payload, this only stops absurd reads.
const MAX_UPLOAD_BYTES = 8 * 1024 * 1024;
// Breathing room so an imported signature does not touch the pad's edges.
const IMAGE_INSET = 8;

export default class SignaturePad extends LightningElement {
  @api label = "Signature";

  canvas;
  context;
  drawing = false;
  // Distinct from "the canvas is blank": a cleared pad must not count as a signature.
  hasMark = false;
  errorMessage;

  connectedCallback() {
    // Document-level, so pasting works without hunting for the right element to focus.
    this.pasteListener = (event) => this.handlePaste(event);
    document.addEventListener("paste", this.pasteListener);
  }

  disconnectedCallback() {
    document.removeEventListener("paste", this.pasteListener);
  }

  renderedCallback() {
    if (this.canvas) {
      return;
    }
    this.canvas = this.template.querySelector("canvas");
    if (!this.canvas) {
      return;
    }
    this.resizeCanvas();
    this.context = this.canvas.getContext("2d");
    this.context.lineWidth = LINE_WIDTH;
    this.context.lineCap = "round";
    this.context.lineJoin = "round";
    this.context.strokeStyle = STROKE_COLOR;
  }

  // The drawing buffer is sized in real pixels.
  resizeCanvas() {
    const ratio = window.devicePixelRatio || 1;
    const rect = this.canvas.getBoundingClientRect();
    this.canvas.width = rect.width * ratio;
    this.canvas.height = rect.height * ratio;
    const context = this.canvas.getContext("2d");
    context.scale(ratio, ratio);
  }

  // Canvas size in CSS pixels - what drawing coordinates are expressed in.
  get canvasSize() {
    const ratio = window.devicePixelRatio || 1;
    return {
      width: this.canvas.width / ratio,
      height: this.canvas.height / ratio
    };
  }

  markChanged(hasMark) {
    this.hasMark = hasMark;
    this.dispatchEvent(new CustomEvent("change", { detail: { hasMark } }));
  }

  // Drawing

  pointFrom(event) {
    const rect = this.canvas.getBoundingClientRect();
    return { x: event.clientX - rect.left, y: event.clientY - rect.top };
  }

  handlePointerDown(event) {
    event.preventDefault();
    this.drawing = true;
    // Capture keeps the stroke attached to this canvas when the finger leaves its edge mid-mark.
    this.canvas.setPointerCapture(event.pointerId);
    const point = this.pointFrom(event);
    this.context.beginPath();
    this.context.moveTo(point.x, point.y);
  }

  handlePointerMove(event) {
    if (!this.drawing) {
      return;
    }
    event.preventDefault();
    const point = this.pointFrom(event);
    this.context.lineTo(point.x, point.y);
    this.context.stroke();
    this.markChanged(true);
  }

  handlePointerUp(event) {
    if (!this.drawing) {
      return;
    }
    this.drawing = false;
    if (this.canvas.hasPointerCapture(event.pointerId)) {
      this.canvas.releasePointerCapture(event.pointerId);
    }
    // A tap with no movement is still a mark.
    this.markChanged(true);
  }

  // Upload and paste

  handleUploadClick() {
    this.errorMessage = undefined;
    this.template.querySelector("input[type='file']").click();
  }

  handleFileChange(event) {
    const file = event.target.files?.[0];
    this.acceptFile(file);
    // Cleared so choosing the SAME file again still fires a change event.
    event.target.value = "";
  }

  handlePaste(event) {
    const items = event.clipboardData?.items ?? [];
    for (const item of items) {
      if (item.type?.startsWith("image/")) {
        event.preventDefault();
        this.errorMessage = undefined;
        this.acceptFile(item.getAsFile());
        return;
      }
    }
  }

  acceptFile(file) {
    if (!file) {
      return;
    }
    if (!file.type?.startsWith("image/")) {
      this.errorMessage = "That file isn't an image. Use a PNG or JPG.";
      return;
    }
    if (file.size > MAX_UPLOAD_BYTES) {
      this.errorMessage = "That image is too large. Use one under 8MB.";
      return;
    }
    const reader = new FileReader();
    reader.onload = () => this.drawImage(reader.result);
    reader.onerror = () => {
      this.errorMessage = "That image couldn't be read. Try another one.";
    };
    reader.readAsDataURL(file);
  }

  // Scales an imported signature to fit the pad, centred and aspect-correct, replacing whatever is on the canvas.
  drawImage(dataUrl) {
    const image = new Image();
    image.onload = () => {
      const { width, height } = this.canvasSize;
      const maxWidth = width - IMAGE_INSET * 2;
      const maxHeight = height - IMAGE_INSET * 2;
      const scale = Math.min(maxWidth / image.width, maxHeight / image.height);
      const drawWidth = image.width * scale;
      const drawHeight = image.height * scale;

      this.context.clearRect(0, 0, this.canvas.width, this.canvas.height);
      this.context.drawImage(image, (width - drawWidth) / 2, (height - drawHeight) / 2, drawWidth, drawHeight);
      this.markChanged(true);
    };
    image.onerror = () => {
      this.errorMessage = "That image couldn't be read. Try another one.";
    };
    image.src = dataUrl;
  }

  // State

  @api
  clear() {
    if (!this.context) {
      return;
    }
    this.context.clearRect(0, 0, this.canvas.width, this.canvas.height);
    this.errorMessage = undefined;
    this.markChanged(false);
  }

  handleClear() {
    this.clear();
  }

  // The signature as a PNG data URL, or null when nothing has been provided.
  @api
  get signatureImage() {
    return this.hasMark && this.canvas ? this.canvas.toDataURL("image/png") : null;
  }

  @api
  get isEmpty() {
    return !this.hasMark;
  }
}
