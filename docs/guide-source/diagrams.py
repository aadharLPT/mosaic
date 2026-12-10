#!/usr/bin/env python3
"""
Draws the figures used by the project document.

Pure Pillow, no external renderer, so the figures regenerate anywhere Python runs. Everything is
drawn at SUPERSAMPLE x the final size and downsampled once, which is what keeps the rounded
corners and diagonal arrowheads clean - Pillow has no anti-aliased primitives of its own.

Usage: python docs/guide-source/diagrams.py [out-dir]
"""

import os
import sys
from PIL import Image, ImageDraw, ImageFont

SUPERSAMPLE = 3

FONT_DIR = "C:/Windows/Fonts/"
REGULAR = FONT_DIR + "segoeui.ttf"
BOLD = FONT_DIR + "segoeuib.ttf"
MONO = FONT_DIR + "consola.ttf"

INK = (32, 33, 36)
MUTED = (95, 99, 104)
LINE = (128, 134, 139)

# Fill / border pairs. Chosen to stay distinguishable when printed in greyscale.
OURS = ((232, 240, 254), (26, 115, 232))  # blue    - code this project owns
PLATFORM = ((241, 243, 244), (128, 134, 139))  # grey  - Salesforce / RCA managed
DATA = ((254, 247, 224), (176, 96, 0))  # amber  - metadata and assets
GUEST = ((230, 244, 234), (19, 115, 51))  # green  - guest-facing surface
AUTHORITY = ((252, 232, 230), (197, 34, 31))  # red   - the system of record
WHITE = ((255, 255, 255), (200, 204, 208))


def font(path, size):
    return ImageFont.truetype(path, size * SUPERSAMPLE)


def s(v):
    """Scale a design coordinate to render space."""
    return int(round(v * SUPERSAMPLE))


class Canvas:
    def __init__(self, width, height, background=(255, 255, 255)):
        self.width = width
        self.height = height
        self.img = Image.new("RGB", (s(width), s(height)), background)
        self.d = ImageDraw.Draw(self.img)

    def save(self, path):
        out = self.img.resize((self.width, self.height), Image.LANCZOS)
        out.save(path, "PNG")
        print("wrote", path, out.size)

    def text(self, x, y, value, f, fill=INK, anchor="la"):
        self.d.text((s(x), s(y)), value, font=f, fill=fill, anchor=anchor)

    def box(self, x0, y0, x1, y1, palette, radius=10, width=2, dashed=False):
        fill, border = palette
        if dashed:
            self.d.rounded_rectangle(
                [s(x0), s(y0), s(x1), s(y1)], radius=s(radius), fill=fill, outline=None
            )
            self._dashed_rect(x0, y0, x1, y1, border, width)
        else:
            self.d.rounded_rectangle(
                [s(x0), s(y0), s(x1), s(y1)],
                radius=s(radius),
                fill=fill,
                outline=border,
                width=s(width),
            )

    def _dashed_rect(self, x0, y0, x1, y1, color, width, dash=9, gap=7):
        for (ax, ay, bx, by) in [
            (x0, y0, x1, y0),
            (x1, y0, x1, y1),
            (x1, y1, x0, y1),
            (x0, y1, x0, y0),
        ]:
            length = max(abs(bx - ax), abs(by - ay))
            steps = max(1, int(length // (dash + gap)))
            for i in range(steps + 1):
                t0 = i * (dash + gap) / length if length else 0
                t1 = min(1.0, (i * (dash + gap) + dash) / length) if length else 0
                if t0 >= 1:
                    break
                self.d.line(
                    [
                        s(ax + (bx - ax) * t0),
                        s(ay + (by - ay) * t0),
                        s(ax + (bx - ax) * t1),
                        s(ay + (by - ay) * t1),
                    ],
                    fill=color,
                    width=s(width),
                )

    def panel(self, x0, y0, x1, y1, palette, title, lines=None, title_size=17, body_size=14,
              radius=10, width=2, dashed=False, title_color=None, pad=14, mono_lines=False):
        self.box(x0, y0, x1, y1, palette, radius=radius, width=width, dashed=dashed)
        tf = font(BOLD, title_size)
        bf = font(MONO if mono_lines else REGULAR, body_size)
        cx = (x0 + x1) / 2
        lines = lines or []
        total = title_size * 1.35 + (len(lines) * body_size * 1.42)
        if lines:
            total += 6
        y = (y0 + y1) / 2 - total / 2
        self.text(cx, y, title, tf, fill=title_color or palette[1], anchor="ma")
        y += title_size * 1.35 + (6 if lines else 0)
        for ln in lines:
            self.text(cx, y, ln, bf, fill=MUTED, anchor="ma")
            y += body_size * 1.42

    def polyline(self, points, color=LINE, width=3, head=13, dashed=False):
        """An elbowed connector. Only the final segment gets an arrowhead."""
        for i in range(len(points) - 2):
            (ax, ay), (bx, by) = points[i], points[i + 1]
            self._segment(ax, ay, bx, by, color, width, dashed)
        (ax, ay), (bx, by) = points[-2], points[-1]
        self.arrow(ax, ay, bx, by, color=color, width=width, head=head, dashed=dashed)

    def _segment(self, x0, y0, x1, y1, color, width, dashed):
        import math

        if not dashed:
            self.d.line([s(x0), s(y0), s(x1), s(y1)], fill=color, width=s(width))
            return
        length = math.hypot(x1 - x0, y1 - y0) or 1
        steps = max(1, int(length // 16))
        for i in range(steps):
            t0, t1 = i / steps, (i + 0.55) / steps
            self.d.line(
                [s(x0 + (x1 - x0) * t0), s(y0 + (y1 - y0) * t0),
                 s(x0 + (x1 - x0) * t1), s(y0 + (y1 - y0) * t1)],
                fill=color, width=s(width),
            )

    def arrow(self, x0, y0, x1, y1, color=LINE, width=3, head=13, dashed=False, double=False):
        import math

        if dashed:
            length = math.hypot(x1 - x0, y1 - y0)
            steps = max(1, int(length // 16))
            for i in range(steps):
                t0, t1 = i / steps, (i + 0.55) / steps
                self.d.line(
                    [
                        s(x0 + (x1 - x0) * t0),
                        s(y0 + (y1 - y0) * t0),
                        s(x0 + (x1 - x0) * t1),
                        s(y0 + (y1 - y0) * t1),
                    ],
                    fill=color,
                    width=s(width),
                )
        else:
            self.d.line([s(x0), s(y0), s(x1), s(y1)], fill=color, width=s(width))
        ang = math.atan2(y1 - y0, x1 - x0)
        for spread in (2.7, -2.7):
            self.d.line(
                [
                    s(x1),
                    s(y1),
                    s(x1 + head * math.cos(ang + spread)),
                    s(y1 + head * math.sin(ang + spread)),
                ],
                fill=color,
                width=s(width),
            )
        if double:
            back = ang + math.pi
            for spread in (2.7, -2.7):
                self.d.line(
                    [
                        s(x0),
                        s(y0),
                        s(x0 + head * math.cos(back + spread)),
                        s(y0 + head * math.sin(back + spread)),
                    ],
                    fill=color,
                    width=s(width),
                )

    def label(self, x, y, value, size=13, fill=MUTED, anchor="mm", bold=False, bg=None):
        f = font(BOLD if bold else REGULAR, size)
        if bg:
            w = self.d.textlength(value, font=f) / SUPERSAMPLE
            h = size * 1.2
            self.d.rectangle(
                [s(x - w / 2 - 5), s(y - h / 2 - 2), s(x + w / 2 + 5), s(y + h / 2 + 2)],
                fill=bg,
            )
        self.text(x, y, value, f, fill=fill, anchor=anchor)


# ---------------------------------------------------------------------------------------------
# Type scale.
#
# These are design units on a 2400-unit-wide canvas placed at 6.69 inches in the document, so one
# design unit prints at about 0.2 pt. A body line at 34 is therefore roughly 6.5 pt, which is the
# floor for a readable figure annotation. Everything is sized backwards from that: if a box needs
# more text than fits at this scale, the text belongs in the prose, not in the figure.
# ---------------------------------------------------------------------------------------------
T_FIG = 58
T_SUB = 36
T_BAND = 40
T_BOX = 44
T_BODY = 34
T_SMALL = 30


# ---------------------------------------------------------------------------------------------
# Figure 1 - system architecture
# ---------------------------------------------------------------------------------------------
def figure_architecture(path):
    c = Canvas(2400, 2270)
    L0, L1 = 150, 1160
    R0, R1 = 1240, 2250
    LANE_L, LANE_R = 62, 2338
    LCX, RCX = (L0 + L1) / 2, (R0 + R1) / 2

    c.label(1200, 60, "3D CONFIGURATOR FOR SALESFORCE REVENUE CLOUD", size=T_FIG, bold=True,
            fill=INK)
    c.label(1200, 130, "One product model, two audiences, one system of record", size=T_SUB,
            fill=MUTED)

    c.panel(L0, 210, L1, 320, WHITE, "SALES REP", ["Signed in to Salesforce"],
            title_size=T_BOX, body_size=T_BODY, title_color=INK)
    c.panel(R0, 210, R1, 320, WHITE, "CUSTOMER", ["Public link, no login"],
            title_size=T_BOX, body_size=T_BODY, title_color=INK)

    c.arrow(LCX, 325, LCX, 385, width=4, head=18)
    c.arrow(RCX, 325, RCX, 385, width=4, head=18)

    c.box(L0, 390, L1, 910, ((250, 251, 252), (128, 134, 139)), radius=14, width=3, dashed=True)
    c.label(LCX, 440, "NATIVE CONFIGURATOR  ·  cloned Screen Flow", size=T_BAND, bold=True,
            fill=INK)
    c.panel(L0 + 30, 480, L1 - 30, 660, PLATFORM, "Standard RCA components",
            ["Data Manager · Attributes Panel · Option Groups",
             "Pricing Summary · Footer   (all unchanged)"],
            title_size=T_BOX, body_size=T_BODY)
    c.panel(L0 + 30, 690, L1 - 30, 880, OURS, "product3dViewer   (our LWC)",
            ["three.js canvas · hotspot dots · camera presets",
             "Renders only. No rules, prices or eligibility."],
            title_size=T_BOX, body_size=T_BODY)

    c.box(R0, 390, R1, 910, ((250, 252, 250), (19, 115, 51)), radius=14, width=3, dashed=True)
    c.label(RCX, 440, "EXPERIENCE CLOUD SITE  ·  /showroom", size=T_BAND, bold=True, fill=INK)
    c.panel(R0 + 30, 480, R1 - 30, 660, GUEST, "showroom   (our LWC)",
            ["Configured build, priced lines, accept and sign",
             "Passcode gate · expiry · revocation"],
            title_size=T_BOX, body_size=T_BODY)
    c.panel(R0 + 30, 690, R1 - 30, 880, OURS, "product3dViewer   (readOnly)",
            ["Same component, same render path. No bridge is",
             "built, so no path from a guest to a write exists."],
            title_size=T_BOX, body_size=T_BODY)

    c.arrow(LCX, 918, LCX, 978, width=4, head=18, double=True)
    c.label(LCX + 80, 948, "publishes  ·  subscribes", size=T_SMALL, fill=MUTED, anchor="lm")
    c.arrow(RCX, 913, RCX, 978, width=4, head=18)

    c.panel(L0, 985, L1, 1165, PLATFORM, "Lightning Message Service",
            ["lightning__productConfigurator_notification",
             "Two-way sync with RCA's own panels"],
            title_size=T_BOX, body_size=T_BODY)
    c.panel(R0, 985, R1, 1165, GUEST, "ShowroomController   (Apex)",
            ["Allowlisted ShowroomView projection only.",
             "Never a raw Quote or QuoteLineItem."],
            title_size=T_BOX, body_size=T_BODY)

    c.arrow(LCX, 1170, LCX, 1230, width=4, head=18)
    c.panel(L0, 1235, L1, 1425, OURS, "configuratorBridge   (LWC module)",
            ["THE ONLY RCA-COUPLED CODE.",
             "getState() · applySelection() · onExternalChange()"],
            title_size=T_BOX, body_size=T_BODY)

    c.arrow(LCX, 1430, LCX, 1490, width=4, head=18)
    c.panel(L0, 1495, L1, 1645, PLATFORM, "ConfiguratorApiService   (Apex)",
            ["Self-callout via Named Credential"],
            title_size=T_BOX, body_size=T_BODY)

    c.arrow(LCX, 1650, LCX, 1720, width=4, head=18)
    c.arrow(RCX, 1170, RCX, 1720, width=4, head=18)
    c.panel(L0, 1725, R1, 1955, AUTHORITY,
            "SALESFORCE REVENUE CLOUD ADVANCED  -  the single source of truth",
            ["Configuration rules  ·  eligibility  ·  pricing  ·  quoting",
             "Quote · QuoteLineItem · QuoteLineItemAttribute · Product2 · ProductComponentGroup"],
            title_size=50, body_size=T_BODY)

    c.d.line([s(L0), s(2015), s(R1), s(2015)], fill=(218, 220, 224), width=s(3))
    c.label(1200, 2015, "AUTHORING INPUTS  -  what a new product needs; none of it is code",
            size=T_BAND, bold=True, fill=MUTED, anchor="mm", bg=(255, 255, 255))

    c.panel(L0, 2060, L1, 2240, DATA, "Configurator_Asset__mdt",
            ["Part rows + Style Rule rows, per Product Family",
             "Adding a product is authoring records here."],
            title_size=T_BOX, body_size=T_BODY)
    c.panel(R0, 2060, R1, 2240, DATA, "Static Resources",
            ["One .glb model per part · three.js r128 bundle",
             "Served from the org, never from the internet."],
            title_size=T_BOX, body_size=T_BODY)

    c.polyline([(L0, 2150), (LANE_L, 2150), (LANE_L, 785), (L0 + 30, 785)],
               color=(176, 96, 0), width=4, head=18, dashed=True)
    c.polyline([(R1, 2150), (LANE_R, 2150), (LANE_R, 785), (R1 - 30, 785)],
               color=(176, 96, 0), width=4, head=18, dashed=True)
    c.label(LANE_L + 18, 1480, "renders from", size=T_SMALL, fill=(176, 96, 0), anchor="lm",
            bg=(255, 255, 255))
    c.label(LANE_R - 18, 1480, "renders from", size=T_SMALL, fill=(176, 96, 0), anchor="rm",
            bg=(255, 255, 255))

    c.save(path)


# ---------------------------------------------------------------------------------------------
# Figure 2 - the round trip
# ---------------------------------------------------------------------------------------------
def figure_roundtrip(path):
    c = Canvas(2400, 1500)
    c.label(1200, 55, "WHAT HAPPENS WHEN A REP CLICKS", size=T_FIG, bold=True, fill=INK,
            anchor="ma")
    c.label(1200, 130, "The viewer asks. Revenue Cloud decides. The scene redraws from the answer.",
            size=T_SUB, fill=MUTED, anchor="ma")

    steps = [
        ("1", "Rep clicks a dot", "on the 3D model, or ticks the\nsame option in RCA's panel",
         OURS),
        ("2", "The viewer publishes", "an isSelected message on the\nconfigurator message channel",
         OURS),
        ("3", "Revenue Cloud decides", "runs rules, checks eligibility,\nreprices the transaction",
         AUTHORITY),
        ("4", "RCA answers", "with the full updated state,\nnot a diff", AUTHORITY),
        ("5", "The scene rebuilds", "parsed once, everything\nderived from that answer", OURS),
        ("6", "Save and Exit", "RCA writes real quote lines.\nNothing else writes them.", PLATFORM),
    ]

    bw, bh, gap, row_gap = 740, 290, 40, 230
    x0, y0 = 50, 230
    for i, (num, title, body, palette) in enumerate(steps):
        col, row = i % 3, i // 3
        bx = x0 + col * (bw + gap)
        by = y0 + row * (bh + row_gap)
        c.box(bx, by, bx + bw, by + bh, palette, radius=14, width=3)
        c.d.ellipse([s(bx + 34), s(by + 32), s(bx + 126), s(by + 124)], fill=palette[1])
        c.label(bx + 80, by + 78, num, size=52, bold=True, fill=(255, 255, 255))
        c.label(bx + 152, by + 78, title, size=T_BOX, bold=True, fill=palette[1], anchor="lm")
        yy = by + 160
        for ln in body.split("\n"):
            c.label(bx + 40, yy, ln, size=T_BODY, fill=MUTED, anchor="lt")
            yy += 52

        if col < 2:
            c.arrow(bx + bw + 6, by + bh / 2, bx + bw + gap - 6, by + bh / 2, width=5, head=20)
        elif row == 0:
            mid = by + bh + row_gap / 2
            c.polyline([(bx + bw / 2, by + bh + 6), (bx + bw / 2, mid), (x0 + bw / 2, mid),
                        (x0 + bw / 2, by + bh + row_gap - 6)], width=5, head=20)

    c.panel(50, 1290, 2350, 1460, WHITE, "The rule this enforces",
            ["The viewer never decides anything. If Revenue Cloud rejects a change the model "
             "simply does not move -",
             "there is no optimistic state to roll back, and no second copy of the rules to keep "
             "in step."],
            title_size=T_BOX, body_size=T_BODY, title_color=INK)
    c.save(path)


# ---------------------------------------------------------------------------------------------
# Figure 3 - what onboarding a product actually creates
# ---------------------------------------------------------------------------------------------
def figure_onboarding(path):
    c = Canvas(2400, 1830)
    c.label(1200, 55, "WHAT YOU CREATE TO ADD A PRODUCT", size=T_FIG, bold=True, fill=INK,
            anchor="ma")
    c.label(1200, 130, "Six artefacts. No Apex, no JavaScript, no flow clone.", size=T_SUB,
            fill=MUTED, anchor="ma")

    rows = [
        ("A", "3D MODELS", DATA,
         "One .glb per part, deployed as a Static Resource",
         "+Y up  ·  metres  ·  origin at the mounting face  ·  under 5 MB"),
        ("B", "SELLABLE PRODUCTS", PLATFORM,
         "Product2  +  PricebookEntry  +  ProductSellingModelOption",
         "One record per part. Without all three it cannot be sold."),
        ("C", "FINDABLE PRODUCTS", PLATFORM,
         "ProductCategoryProduct  -  the bundle only, never its components",
         "Without it the bundle never appears in Add Products."),
        ("D", "BUNDLE STRUCTURE", PLATFORM,
         "ProductComponentGroup  +  ProductRelatedComponent",
         "Groups with min and max counts, and what may go in each."),
        ("E", "ATTRIBUTES   (optional)", PLATFORM,
         "AttributeDefinition  ->  picklist  ->  classification  ->  product",
         "For choices that change a part rather than add one."),
        ("F", "VIEWER METADATA", OURS,
         "Configurator_Asset__mdt  -  Part rows and Style Rule rows",
         "The only deployable artefact. This is where 3D lives."),
    ]

    y = 210
    for tag, title, palette, main, sub in rows:
        c.box(50, y, 2350, y + 210, palette, radius=14, width=3)
        c.d.rounded_rectangle([s(85), s(y + 32), s(85 + 120), s(y + 178)], radius=s(10),
                              fill=palette[1])
        c.label(145, y + 105, tag, size=64, bold=True, fill=(255, 255, 255))
        c.label(250, y + 62, title, size=46, bold=True, fill=palette[1], anchor="lm")
        c.label(250, y + 122, main, size=36, fill=INK, anchor="lm")
        c.label(250, y + 172, sub, size=32, fill=MUTED, anchor="lm")
        y += 232

    c.panel(50, y + 20, 2350, y + 200, WHITE, "Then two things a human must do by hand",
            ["ProductConfigFlowAssignment points the bundle at the configurator flow.",
             "Setup -> Decision Tables -> Refresh, or the new product cannot be priced."],
            title_size=T_BOX, body_size=T_BODY, title_color=INK)
    c.save(path)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    os.makedirs(out, exist_ok=True)
    figure_architecture(os.path.join(out, "fig1-architecture.png"))
    figure_roundtrip(os.path.join(out, "fig2-roundtrip.png"))
    figure_onboarding(os.path.join(out, "fig3-onboarding.png"))


if __name__ == "__main__":
    main()


