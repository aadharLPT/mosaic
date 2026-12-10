#!/usr/bin/env python3
"""
Builds docs/3D-Configurator-Handbook.docx - the architecture, product-onboarding guide and
operations runbook, in one self-contained file.

The document is generated rather than hand-written so it can be regenerated after any change:
edit the content below, re-run, and the .docx is rebuilt with the figures.

    pip install python-docx pillow
    python docs/guide-source/diagrams.py docs/guide-source/figures
    python docs/guide-source/build_doc.py

House style follows CLAUDE.md: plain hyphens, never em dashes.
"""

import os
import sys

from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor

HERE = os.path.dirname(os.path.abspath(__file__))
FIGURES = os.path.join(HERE, "figures")
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(REPO, "docs", "3D-Configurator-Handbook.docx")

BODY_WIDTH = 6.69  # inches of usable width on A4 with 20mm margins

INK = RGBColor(0x20, 0x21, 0x24)
MUTED = RGBColor(0x5F, 0x63, 0x68)
BLUE = RGBColor(0x1A, 0x73, 0xE8)
DARKBLUE = RGBColor(0x0B, 0x39, 0x6B)
RED = RGBColor(0xC5, 0x22, 0x1F)
AMBER = RGBColor(0xB0, 0x60, 0x00)
GREEN = RGBColor(0x13, 0x73, 0x33)

CALLOUTS = {
    "rule": ("1A73E8", "E8F0FE", "RULE"),
    "trap": ("C5221F", "FCE8E6", "TRAP"),
    "tip": ("137333", "E6F4EA", "TIP"),
    "warn": ("B06000", "FEF7E0", "IMPORTANT"),
}


# ================================================================================ docx plumbing
def shade(element, hex_fill):
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), hex_fill)
    element.append(shd)


def cell_shade(cell, hex_fill):
    shade(cell._tc.get_or_add_tcPr(), hex_fill)


def para_shade(paragraph, hex_fill):
    shade(paragraph._p.get_or_add_pPr(), hex_fill)


def set_borders(element, spec):
    """spec: {'left': (size_eighths_pt, hex)} - anything omitted is set to none."""
    tag = "w:tcBorders" if element.tag.endswith("tcPr") else "w:pBdr"
    borders = OxmlElement(tag)
    for edge in ("top", "left", "bottom", "right"):
        b = OxmlElement("w:" + edge)
        if edge in spec:
            size, color = spec[edge]
            b.set(qn("w:val"), "single")
            b.set(qn("w:sz"), str(size))
            b.set(qn("w:space"), "6")
            b.set(qn("w:color"), color)
        else:
            b.set(qn("w:val"), "nil")
        borders.append(b)
    element.append(borders)


def fixed_layout(table, total_inches):
    """Word ignores cell widths unless the table is told not to autofit."""
    tblPr = table._tbl.tblPr
    layout = OxmlElement("w:tblLayout")
    layout.set(qn("w:type"), "fixed")
    tblPr.append(layout)
    width = OxmlElement("w:tblW")
    width.set(qn("w:w"), str(int(total_inches * 1440)))
    width.set(qn("w:type"), "dxa")
    tblPr.append(width)


def table_borders(table, hex_color="D6DAE0", size=4):
    tblPr = table._tbl.tblPr
    borders = OxmlElement("w:tblBorders")
    for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
        b = OxmlElement("w:" + edge)
        b.set(qn("w:val"), "single" if hex_color else "nil")
        b.set(qn("w:sz"), str(size))
        b.set(qn("w:space"), "0")
        b.set(qn("w:color"), hex_color or "auto")
        borders.append(b)
    tblPr.append(borders)


def page_break_before(paragraph):
    pPr = paragraph._p.get_or_add_pPr()
    pPr.append(OxmlElement("w:pageBreakBefore"))


def keep_lines(paragraph):
    """Keep every line of this paragraph on one page. Word ignores it if it cannot be honoured."""
    paragraph._p.get_or_add_pPr().append(OxmlElement("w:keepLines"))


def cant_split(table):
    """Stop a row breaking mid-cell across a page boundary."""
    for row in table.rows:
        row._tr.get_or_add_trPr().append(OxmlElement("w:cantSplit"))


def keep_with_next(paragraph):
    pPr = paragraph._p.get_or_add_pPr()
    el = OxmlElement("w:keepNext")
    pPr.append(el)


def add_field(paragraph, instruction):
    run = paragraph.add_run()
    begin = OxmlElement("w:fldChar")
    begin.set(qn("w:fldCharType"), "begin")
    instr = OxmlElement("w:instrText")
    instr.set(qn("xml:space"), "preserve")
    instr.text = instruction
    sep = OxmlElement("w:fldChar")
    sep.set(qn("w:fldCharType"), "separate")
    placeholder = OxmlElement("w:t")
    placeholder.text = " "
    end = OxmlElement("w:fldChar")
    end.set(qn("w:fldCharType"), "end")
    for node in (begin, instr, sep, placeholder, end):
        run._r.append(node)
    return run


class Doc:
    def __init__(self):
        self.d = Document()
        self._page_setup()
        self._styles()
        self.figure_number = 0
        self.table_number = 0

    # ---------------------------------------------------------------- setup
    def _page_setup(self):
        s = self.d.sections[0]
        s.page_width = Inches(8.27)
        s.page_height = Inches(11.69)
        for attr, value in (
            ("top_margin", 0.79),
            ("bottom_margin", 0.79),
            ("left_margin", 0.79),
            ("right_margin", 0.79),
        ):
            setattr(s, attr, Inches(value))

    def _styles(self):
        st = self.d.styles
        normal = st["Normal"]
        normal.font.name = "Segoe UI"
        normal.font.size = Pt(10)
        normal.font.color.rgb = INK
        normal._element.rPr.rFonts.set(qn("w:eastAsia"), "Segoe UI")
        pf = normal.paragraph_format
        pf.space_after = Pt(7)
        pf.line_spacing = 1.13

        specs = [
            ("Heading 1", 20, True, DARKBLUE, 20, 9),
            ("Heading 2", 14.5, True, BLUE, 16, 6),
            ("Heading 3", 11.5, True, INK, 12, 4),
            ("Heading 4", 10, True, MUTED, 10, 3),
        ]
        for name, size, bold, color, before, after in specs:
            s = st[name]
            s.font.name = "Segoe UI"
            s.font.size = Pt(size)
            s.font.bold = bold
            s.font.color.rgb = color
            s.paragraph_format.space_before = Pt(before)
            s.paragraph_format.space_after = Pt(after)
            s.paragraph_format.keep_with_next = True

        for name in ("List Bullet", "List Number"):
            s = st[name]
            s.font.name = "Segoe UI"
            s.font.size = Pt(10)
            s.paragraph_format.space_after = Pt(3)
            s.paragraph_format.line_spacing = 1.1

    def update_fields_on_open(self):
        settings = self.d.settings.element
        el = OxmlElement("w:updateFields")
        el.set(qn("w:val"), "true")
        settings.append(el)

    # ---------------------------------------------------------------- blocks
    def h1(self, text, page_break=True):
        heading = self.d.add_heading(text, 1)
        if page_break:
            page_break_before(heading)
        return heading

    def h2(self, text):
        return self.d.add_heading(text, 2)

    def h3(self, text):
        return self.d.add_heading(text, 3)

    def h4(self, text):
        return self.d.add_heading(text, 4)

    def p(self, text="", size=None, bold=False, italic=False, color=None, after=None,
          align=None, mono=False):
        par = self.d.add_paragraph()
        self._runs(par, text, mono=mono)
        for run in par.runs:
            if size:
                run.font.size = Pt(size)
            if bold:
                run.font.bold = True
            if italic:
                run.font.italic = True
            if color is not None:
                run.font.color.rgb = color
        if after is not None:
            par.paragraph_format.space_after = Pt(after)
        if align:
            par.alignment = align
        return par

    def _runs(self, par, text, mono=False):
        """Inline markup: **bold**, `code`."""
        import re

        for chunk in re.split(r"(\*\*[^*]+\*\*|`[^`]+`)", text):
            if not chunk:
                continue
            if chunk.startswith("**") and chunk.endswith("**"):
                r = par.add_run(chunk[2:-2])
                r.font.bold = True
            elif chunk.startswith("`") and chunk.endswith("`"):
                r = par.add_run(chunk[1:-1])
                r.font.name = "Consolas"
                r.font.size = Pt(9)
                r.font.color.rgb = RGBColor(0x0B, 0x39, 0x6B)
            else:
                r = par.add_run(chunk)
                if mono:
                    r.font.name = "Consolas"
                    r.font.size = Pt(9)
        return par

    def bullets(self, items, numbered=False, level=0):
        style = "List Number" if numbered else "List Bullet"
        for item in items:
            par = self.d.add_paragraph(style=style)
            self._runs(par, item)
            par.paragraph_format.left_indent = Inches(0.25 + 0.25 * level)
            if level:
                par.style = self.d.styles["List Bullet 2" if not numbered else "List Number 2"]
                par.paragraph_format.left_indent = Inches(0.25 + 0.25 * level)

    def code(self, text, caption=None):
        par = self.d.add_paragraph()
        pf = par.paragraph_format
        pf.left_indent = Inches(0.1)
        pf.right_indent = Inches(0.05)
        pf.space_before = Pt(4)
        pf.space_after = Pt(8)
        pf.line_spacing = 1.05
        para_shade(par, "F5F7F9")
        set_borders(par._p.get_or_add_pPr(), {"left": (18, "1A73E8")})
        keep_lines(par)
        lines = text.strip("\n").split("\n")
        for i, line in enumerate(lines):
            run = par.add_run(line)
            run.font.name = "Consolas"
            run.font.size = Pt(8.5)
            run.font.color.rgb = RGBColor(0x1B, 0x1F, 0x23)
            if i < len(lines) - 1:
                run.add_break()
        return par

    def callout(self, kind, title, body):
        accent, fill, tag = CALLOUTS[kind]
        table = self.d.add_table(rows=1, cols=1)
        table.alignment = WD_TABLE_ALIGNMENT.LEFT
        table.autofit = False
        fixed_layout(table, BODY_WIDTH)
        cell = table.cell(0, 0)
        cell.width = Inches(BODY_WIDTH)
        cell_shade(cell, fill)
        set_borders(cell._tc.get_or_add_tcPr(), {"left": (30, accent)})
        cell.paragraphs[0].text = ""

        head = cell.paragraphs[0]
        head.paragraph_format.space_after = Pt(2)
        r = head.add_run(tag + "   ")
        r.font.bold = True
        r.font.size = Pt(7.5)
        r.font.color.rgb = RGBColor.from_string(accent)
        r2 = head.add_run(title)
        r2.font.bold = True
        r2.font.size = Pt(9.5)
        r2.font.color.rgb = INK

        body_par = cell.add_paragraph()
        body_par.paragraph_format.space_after = Pt(2)
        self._runs(body_par, body)
        for run in body_par.runs:
            if run.font.size is None:
                run.font.size = Pt(9.5)
        keep_lines(head)
        keep_lines(body_par)
        cant_split(table)
        self.d.add_paragraph().paragraph_format.space_after = Pt(2)
        return table

    def table(self, headers, rows, widths=None, caption=None, font_size=8.5,
              header_fill="0B396B", zebra=True, align_right=(), show_header=True,
              border="D6DAE0"):
        if caption:
            self.table_number += 1
            cap = self.d.add_paragraph()
            cap.paragraph_format.space_after = Pt(3)
            r = cap.add_run("Table %d.  %s" % (self.table_number, caption))
            r.font.size = Pt(8.5)
            r.font.bold = True
            r.font.color.rgb = MUTED
            keep_with_next(cap)

        # A short row silently leaves an empty cell in the output, so fail loudly instead.
        for n, row in enumerate(rows):
            if len(row) != len(headers):
                raise ValueError(
                    "table '%s' row %d has %d cells, expected %d"
                    % (caption or headers[0], n, len(row), len(headers))
                )
        widths = widths or [BODY_WIDTH / len(headers)] * len(headers)
        t = self.d.add_table(rows=1 if show_header else 0, cols=len(headers))
        t.alignment = WD_TABLE_ALIGNMENT.LEFT
        t.autofit = False
        fixed_layout(t, sum(widths))
        table_borders(t, border)

        if show_header:
            for i, h in enumerate(headers):
                cell = t.rows[0].cells[i]
                cell.width = Inches(widths[i])
                cell_shade(cell, header_fill)
                par = cell.paragraphs[0]
                par.paragraph_format.space_after = Pt(1)
                par.paragraph_format.space_before = Pt(1)
                run = par.add_run(h)
                run.font.bold = True
                run.font.size = Pt(font_size)
                run.font.color.rgb = RGBColor(0xFF, 0xFF, 0xFF)
            # Repeat the header when a long table breaks across pages.
            trPr = t.rows[0]._tr.get_or_add_trPr()
            trPr.append(OxmlElement("w:tblHeader"))

        for n, row in enumerate(rows):
            cells = t.add_row().cells
            for i, value in enumerate(row):
                cell = cells[i]
                cell.width = Inches(widths[i])
                if zebra and n % 2 == 1:
                    cell_shade(cell, "F5F7F9")
                par = cell.paragraphs[0]
                par.paragraph_format.space_after = Pt(1)
                par.paragraph_format.space_before = Pt(1)
                par.paragraph_format.line_spacing = 1.05
                if i in align_right:
                    par.alignment = WD_ALIGN_PARAGRAPH.RIGHT
                self._runs(par, str(value))
                for run in par.runs:
                    if run.font.size is None or run.font.name != "Consolas":
                        run.font.size = Pt(font_size)
                    else:
                        run.font.size = Pt(font_size - 0.5)
        cant_split(t)
        self.d.add_paragraph().paragraph_format.space_after = Pt(4)
        return t

    def figure(self, filename, caption, width=BODY_WIDTH):
        self.figure_number += 1
        par = self.d.add_paragraph()
        par.alignment = WD_ALIGN_PARAGRAPH.CENTER
        par.paragraph_format.space_before = Pt(6)
        par.paragraph_format.space_after = Pt(4)
        par.add_run().add_picture(os.path.join(FIGURES, filename), width=Inches(width))
        cap = self.d.add_paragraph()
        cap.alignment = WD_ALIGN_PARAGRAPH.CENTER
        cap.paragraph_format.space_after = Pt(12)
        run = cap.add_run("Figure %d.  %s" % (self.figure_number, caption))
        run.font.size = Pt(8.5)
        run.font.italic = True
        run.font.color.rgb = MUTED

    def rule_line(self):
        par = self.d.add_paragraph()
        par.paragraph_format.space_before = Pt(2)
        par.paragraph_format.space_after = Pt(8)
        set_borders(par._p.get_or_add_pPr(), {"bottom": (6, "DADCE0")})

    def footer_page_numbers(self, text):
        footer = self.d.sections[0].footer
        par = footer.paragraphs[0]
        par.alignment = WD_ALIGN_PARAGRAPH.CENTER
        run = par.add_run(text + "     |     ")
        run.font.size = Pt(8)
        run.font.color.rgb = MUTED
        f = add_field(par, "PAGE")
        f.font.size = Pt(8)
        f.font.color.rgb = MUTED

    def save(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        self.d.save(path)
        print("wrote", path)


# ================================================================================== the document
def cover(doc):
    d = doc.d
    for _ in range(4):
        d.add_paragraph()

    p = d.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.LEFT
    r = p.add_run("3D PRODUCT CONFIGURATOR FOR SALESFORCE REVENUE CLOUD")
    r.font.size = Pt(11)
    r.font.bold = True
    r.font.color.rgb = BLUE
    p.paragraph_format.space_after = Pt(2)

    p = d.add_paragraph()
    r = p.add_run("Mosaic")
    r.font.size = Pt(40)
    r.font.bold = True
    r.font.color.rgb = DARKBLUE
    p.paragraph_format.space_after = Pt(0)

    p = d.add_paragraph()
    r = p.add_run("Build it part by part, in 3D.")
    r.font.size = Pt(16)
    r.font.italic = True
    r.font.color.rgb = DARKBLUE
    p.paragraph_format.space_after = Pt(10)

    doc.rule_line()

    p = d.add_paragraph()
    r = p.add_run("Architecture  ·  Product Onboarding Guide  ·  Operations Runbook")
    r.font.size = Pt(13)
    r.font.color.rgb = INK
    p.paragraph_format.space_after = Pt(20)

    doc.p(
        "Mosaic is a product-agnostic 3D viewer that embeds inside the native Revenue Cloud "
        "Advanced product configurator, so a sales rep configures a product visually while Revenue "
        "Cloud remains the sole authority for rules, pricing and quoting. The same viewer renders "
        "the finished configuration to a customer on a public link, with no login. It installs as a "
        "package and is set up from a checklist page inside the org.",
        size=10.5, color=MUTED)

    doc.p(
        "This handbook is written to be sufficient on its own. It explains the architecture, gives "
        "the complete procedure for adding a new 3D product bundle from a set of models to a "
        "working configuration, and carries the runbook for installing and operating the system in "
        "any org.",
        size=10.5, color=MUTED)

    for _ in range(2):
        d.add_paragraph()

    doc.table(
        ["", ""],
        [
            ["Product name", "Mosaic. Shown on the install page, the app, the setup tab and this document."],
            ["Applies to", "Salesforce Revenue Cloud Advanced (Agentforce Revenue Management)"],
            ["Packages", "Unlocked \"Mosaic\" (no namespace) and managed \"Mosaic\" (namespace "
                         "MOSAIC_3D). Same source, two Dev Hubs. See 3.1."],
            ["Released version", "Managed 1.2.0.1, released 14 September 2026, upgrading over "
                                 "1.1.0.1. Later versions upgrade over it."],
            ["Install URL", "https://login.salesforce.com/packaging/installPackage.apexp"
                            "?p0=04tak000000h6TZAAY"],
            ["Setup page", "App Launcher, Mosaic, Mosaic Setup: a twelve-step checklist verified "
                           "live against the org."],
            ["Demo product", "Medical_Cart, shipped in the package and loaded by one button."],
            ["Renderer", "three.js r128, bundled as a static resource, no internet dependency"],
            ["Model format", "glTF 2.0 binary (.glb), metres, +Y up"],
            ["Adding a product", "Metadata and records only. No Apex, no JavaScript, no flow clone."],
            ["Document status", "Regenerate with docs/guide-source/build_doc.py"],
        ],
        widths=[1.6, 5.09], font_size=9, zebra=True, show_header=False, border="DADCE0",
    )


def table_of_contents(doc):
    # Deliberately not a Heading style, so "Contents" does not list itself in the TOC.
    title = doc.p("Contents", size=20, bold=True, color=DARKBLUE, after=9)
    page_break_before(title)
    par = doc.d.add_paragraph()
    add_field(par, 'TOC \\o "1-2" \\h \\z \\u')


# ------------------------------------------------------------------------------ Part 1
def part_architecture(doc):
    doc.h1("Part 1  ·  Architecture")

    doc.h2("1.1  What this system is")
    doc.p(
        "Mosaic is the product name; \"3D configurator\" and \"the viewer\" in this document refer "
        "to it. The native Revenue Cloud product configurator is a Salesforce-managed screen flow. "
        "Mosaic ships a clone of it with a single custom Lightning web component added to the "
        "screen. That component renders the product being configured in 3D and reacts to every "
        "change made in the standard panels beside it. The screen is two columns: the standard "
        "attributes, option groups and summary on the left, the viewer alone on the right, where it "
        "stays on screen while the left column scrolls and gives up canvas height on a short window. "
        "Nothing else about the configurator changes.")
    doc.p(
        "The same component is reused, in a read-only mode, on a public Experience Cloud page so a "
        "customer can inspect the build they are being quoted, and accept it with a signature.")
    doc.p(
        "The whole system is driven by one custom metadata type. Adding a product line means "
        "authoring records, not writing code.")
    doc.p(
        "It is delivered as a Salesforce package. Installing it puts a **Mosaic** app in the App "
        "Launcher whose one tab, **Mosaic Setup**, is a checklist that verifies each post-install "
        "step live against the org and performs the ones it can. The package exists in two forms, "
        "unlocked and managed, described in Part 3; the managed one carries the namespace "
        "`MOSAIC_3D`, and everywhere this document names a component that name is the unqualified "
        "one, as it appears in source.")

    doc.h2("1.2  The rules that govern every change")
    doc.p(
        "These are design constraints, not preferences. Breaking one produces a system that appears "
        "to work and is wrong in ways that only show up in front of a customer.")
    doc.table(
        ["#", "Rule", "Why it exists"],
        [
            ["1", "**The viewer is a view layer only.** Zero constraint logic, zero pricing logic, "
                  "zero eligibility logic in JavaScript.",
             "Revenue Cloud validates every selection. A second copy of the rules in the browser "
             "will drift from the first, and the browser's copy is the one the rep believes."],
            ["2", "**One seam.** All Revenue Cloud coupling lives in `configuratorBridge`.",
             "When the platform's API changes, exactly one module changes. A second caller doubles "
             "the surface that has to be re-verified against every release."],
            ["3", "**No hardcoded product data.** No product names, codes, option lists, slot "
                  "counts or asset URLs in Apex or JavaScript.",
             "Adding a product line must be authoring metadata. The moment a product name enters "
             "code, every future product needs a developer."],
            ["4", "**No customer names in the reusable core.** Not in comments, test data or "
                  "sample metadata.",
             "This asset is shown to competing prospects. Customer-specific products live in data "
             "that can be excluded from a build, never in code."],
            ["5", "**Response-driven rendering.** Every API response returns the full updated "
                  "state. Parse it once, derive everything from it.",
             "Incremental tree updates accumulate divergence. A full re-render from the "
             "authoritative answer cannot drift."],
            ["6", "**Guest surfaces expose allowlisted projections only.** The showroom returns a "
                  "purpose-built DTO, never a raw Quote or QuoteLineItem.",
             "Adding a field to that DTO publishes it to anyone holding the link. The allowlist is "
             "the security control, not a formatting choice."],
        ],
        widths=[0.28, 2.9, 3.51],
        caption="The six invariants.",
    )

    doc.h2("1.3  System architecture")
    doc.figure("fig1-architecture.png",
               "The rep-facing and customer-facing paths share one viewer, one metadata model and "
               "one system of record.")

    doc.p(
        "Reading the diagram top to bottom: two audiences, two surfaces, and everything converging "
        "on Revenue Cloud. The left column is the authenticated path inside the configurator flow; "
        "the right column is the public path. The amber band at the bottom is what an administrator "
        "authors to add a product, and it feeds the viewer, not the platform.")

    doc.h2("1.4  What happens when a rep clicks")
    doc.figure("fig2-roundtrip.png",
               "A selection is a request, not a decision. The scene is redrawn from the answer.")
    doc.p(
        "The consequence worth internalising: there is no optimistic local state. If Revenue Cloud "
        "rejects a change, the model simply does not move, and no rollback logic is needed because "
        "nothing was applied in advance.")

    doc.h2("1.5  The three integration seams")
    doc.table(
        ["Seam", "What it is", "Used for"],
        [
            ["Flow screen component",
             "The viewer targets `lightning__FlowScreen` and is dropped into the cloned "
             "configurator flow's main screen.",
             "Getting the viewer on screen inside the native configurator, and receiving the "
             "product being configured from the Data Manager's `rootProductId` output."],
            ["Lightning Message Service",
             "`lightning__productConfigurator_notification`, a platform channel. Not listed by "
             "metadata queries, which only return custom channels.",
             "Two-way selection and attribute sync with the standard panels. The viewer publishes a "
             "change here; it never writes option state to the database."],
            ["Business API",
             "Headless REST under `/connect/cpq/configurator/actions/`, reached from Apex by "
             "self-callout through a Named Credential.",
             "Reading the transaction state, and any headless mutation. Wrapped exclusively by "
             "`configuratorBridge`."],
        ],
        widths=[1.35, 2.6, 2.74],
        caption="Where this system touches the platform.",
    )

    doc.callout(
        "rule",
        "One owner of option state",
        "The standard option groups and the viewer are two views of the same selection, but only "
        "Revenue Cloud owns it. The viewer publishes intent on the message channel and re-renders "
        "from what comes back. It never writes option state directly while a configurator session "
        "is open - two writers on one transaction is what produces the 'entity is deleted' failure "
        "on Save and Exit.")

    doc.h2("1.6  Component inventory")
    doc.h3("Lightning web components")
    doc.table(
        ["Component", "Role"],
        [
            ["`product3dViewer`",
             "The viewer. Renders the model, projects hotspot dots, owns the header bar, camera "
             "presets, the Arrange placement tool and Save Snapshot. Runs in the flow and, with "
             "`readOnly` set, on the guest page."],
            ["`configuratorBridge`",
             "The only Revenue Cloud-coupled module. Exposes `getState()`, "
             "`applySelection(stepKey, code, selected)` and `onExternalChange(cb)`. Ships two "
             "implementations: `MockBridge` for offline demos and `RcaBridge` for live orgs."],
            ["`showroom`", "The customer-facing page: configured build in 3D, priced lines, "
                           "passcode gate, accept and sign."],
            ["`showroomLinkAction`", "The rep-facing quick action panel that creates, lists, "
                                     "revokes and deletes share links."],
            ["`signaturePad`", "Draw, upload or paste a signature. Org-unaware and reusable; an "
                               "imported image is drawn onto the canvas and re-exported as PNG, so "
                               "every route produces the same payload."],
            ["`quoteConfigurationSection`", "Quote document section: the 3D drawing, the selected "
                                            "options and the included components, per configured "
                                            "bundle."],
            ["`quoteLineTable`", "Quote document section: the line table and the totals block. "
                                 "These replace the standard sections together, because the columns "
                                 "and the totals have to agree."],
            ["`quoteSignatureBlock`", "Quote document section: prints the customer's captured "
                                      "signature when the quote has been signed."],
            ["`quoteDocumentFormat`", "Shared service module so the document sections format money "
                                      "identically. No template, not exposed."],
            ["`configuratorSetupGuide`", "The Mosaic Setup page: the post-install checklist, with "
                                         "a button on every step the page can perform or verify "
                                         "itself, and Mark as complete on the ones it cannot."],
        ],
        widths=[1.65, 5.04],
        caption="Lightning web components.",
    )

    doc.h3("Apex")
    doc.table(
        ["Class", "Role"],
        [
            ["`ProductConfigProvider`",
             "Turns `Configurator_Asset__mdt` into the viewer-config JSON. Also resolves a product "
             "to its family, component option codes, addable product references and the SKU "
             "template. `inherited sharing`, because the guest controller runs without sharing."],
            ["`ConfiguratorApiService`",
             "HTTP transport for the Business API. One entry point, `callAction(action, json)`, "
             "with an allowlist of action names because the value is concatenated into the callout "
             "URL. Also the only source of the Named Credential's name "
             "(`calloutCredentialName()`) and of the package namespace (`packageNamespace()`), "
             "both of which differ between an unpackaged and a managed install."],
            ["`ConfiguratorSetupService`",
             "Feeds the Mosaic Setup page: checks each step against the org, performs the "
             "automatic ones (licences, permission sets, flow registration, custom setting), runs "
             "the credential test callout, creates the quote document template through the "
             "Tooling API, and records Mark as complete."],
            ["`DemoProductSeeder`",
             "Loads the packaged Medical_Cart demo product's org data by running the seed scripts "
             "in `demoSeedScripts` one at a time through the Tooling API's executeAnonymous, via the "
             "same Named Credential the bridge uses."],
            ["`ConfigurationSnapshotService`",
             "Writes the snapshot PNG, derives the SKU and the configuration payload from the "
             "database, stamps the quote line, publishes the drawing onto the quote, copies the "
             "fields to order products, and computes the configuration fingerprint."],
            ["`QuoteDocumentController`", "Feeds the three quote document sections."],
            ["`ShowroomController`",
             "The guest entry point. `without sharing` deliberately, with authorisation resting on "
             "the unguessable token, an expiry check on every request, and the allowlist "
             "projection."],
            ["`ShowroomLinkGenerator`", "Mints, lists, revokes and deletes share links, and files "
                                        "the captured signature onto the quote from the rep's "
                                        "context."],
            ["`ShowroomOtpService`", "Passcode generation, hashing, delivery and verification."],
            ["`ShowroomSignatureService`", "Turns an acceptance into records: token stamped, quote "
                                           "accepted, signature filed."],
            ["`ShowroomTestData`", "Shared `@IsTest` factory for the test classes."],
            ["`OrderItemConfiguration` (trigger)",
             "Copies the three configuration fields from the source quote line onto the order "
             "product, before insert and before update."],
        ],
        widths=[1.85, 4.84],
        caption="Apex classes and triggers.",
    )

    doc.h3("Data model")
    doc.table(
        ["Object", "Purpose"],
        [
            ["`Configurator_Asset__mdt`",
             "The whole 3D model. Two row kinds discriminated by `Record_Type__c`: **Part** (a "
             "piece of the model plus where it sits) and **Style Rule** (what an attribute changes "
             "when set to a value). See Appendix A."],
            ["`Showroom_Token__c`",
             "One record per share link: the token, expiry, status, passcode material, signer "
             "details, captured signature and the signed configuration fingerprint."],
            ["`Configurator_Admin__c`",
             "Hierarchy custom setting: showroom base URL, link expiry days, the placement-mode "
             "switch that reveals the Arrange tool, and `Completed_Manual_Steps__c`, where the "
             "setup page records the steps an administrator has marked complete."],
            ["`QuoteLineItem` and `OrderItem` fields",
             "`Configured_SKU__c`, `Configuration_Payload__c`, `Configuration_Snapshot_Id__c`. The "
             "order product copies are stamped by the trigger."],
            ["`Quote.Saved_Configuration__c`",
             "Rich text holding one `<img>` per configured line, rebuilt from the database on every "
             "save so a second bundle appends rather than overwrites."],
            ["`quoteDocumentTemplate` (static resource)",
             "The Document Builder quote template as a definition. The setup page creates it in the "
             "org as a template of the org's own, because a template that ships inside a package "
             "cannot be rendered to PDF. See 3.6."],
        ],
        widths=[1.85, 4.84],
        caption="Custom objects and fields.",
    )

    doc.h2("1.7  What is stored when a configuration is saved")
    doc.p(
        "Revenue Cloud already persists the configuration itself, as child quote lines and "
        "attribute rows, and restores it exactly when the rep reopens Configure. What it does not "
        "keep is an image of the 3D view, or any single-field summary readable without walking the "
        "component tree. Those are what this system adds.")
    doc.bullets([
        "**`Configured_SKU__c`** - the composed part number. By default the root product code "
        "followed by its component codes; when the base product record carries a `Sku_Template__c`, "
        "the template is rendered from the configured attribute values instead.",
        "**`Configuration_Payload__c`** - the full configuration as JSON: components with "
        "quantities and prices, and every attribute value keyed by its portable "
        "`AttributeDefinition.Code`, each carrying the quote line it belongs to.",
        "**`Configuration_Snapshot_Id__c`** - the ContentDocumentId of the captured PNG. Stable "
        "across re-saves; each save adds a version rather than a second document.",
    ])
    doc.callout(
        "trap",
        "The stored payload is a point-in-time record and is routinely stale",
        "The configurator's Data Manager holds a session's changes until Save and Exit, so a "
        "snapshot taken mid-session necessarily captures the pre-edit state. Anything customer-"
        "facing - the quote document, the showroom - derives the payload live from the database "
        "instead of reading the stored field. Keep that property in anything new.")

    doc.h2("1.8  The customer-facing path")
    doc.p(
        "A rep opens the Create Showroom Link action on a quote and gets a link. The link carries a "
        "cryptographically random token and nothing else: no record id, so a guest has no "
        "Salesforce identifier to probe with, and revoking is a field update rather than a sharing "
        "change.")
    doc.bullets([
        "Optionally the link is passcode-protected. The destination address is fixed by the rep at "
        "creation time and can never be supplied by the guest, which is the property that makes the "
        "gate meaningful. No quote data crosses the wire before verification.",
        "The guest page shows the configured products in 3D with their priced lines, the quote "
        "number, the account name and the validity date. It shows no rep identity and no "
        "list-versus-net or discount information.",
        "Accepting captures a signature - drawn, uploaded or pasted - and flips the quote to "
        "Accepted, with the signature filed against it.",
        "If the quote is edited after acceptance, both sides are told: the customer sees a banner, "
        "and the rep's panel turns amber. This is detected by fingerprinting what the customer was "
        "actually shown, not by comparing modification timestamps, which change constantly for "
        "reasons no customer would recognise as a change.",
    ])
    doc.callout(
        "rule",
        "The guest user is granted one Apex class and nothing else",
        "`Showroom_Guest` grants execution of `ShowroomController` and no object or field "
        "permission of any kind. The controller reads in system mode and returns the allowlisted "
        "projection. Widening guest object access is the change this design exists to avoid; treat "
        "any request to do it as a decision that needs sign-off, not a configuration step.")


# ------------------------------------------------------------------------------ Part 2
def part_onboarding(doc):
    doc.h1("Part 2  ·  Adding a new 3D product bundle")

    doc.p(
        "This is the complete procedure, from a set of 3D models to a product a rep can configure "
        "visually and quote. It requires no Apex, no JavaScript and no new flow. Everything below "
        "is either a Salesforce record or a custom metadata record.")

    doc.figure("fig3-onboarding.png",
               "The six artefacts. Only the last one is deployable metadata; the rest are records "
               "in the target org.")

    doc.table(
        ["Stage", "What you do", "Rough effort"],
        [
            ["1", "Collect the inputs: models, part numbers, prices, option structure", "Depends "
             "entirely on the supplier"],
            ["2", "Prepare and deploy the models as static resources", "An hour for a clean set"],
            ["3", "Decide the structure: what is a component, what is an attribute", "The most "
             "important hour you will spend"],
            ["4", "Create the products, prices and catalog membership", "One setup script"],
            ["5", "Build the bundle structure and any attributes", "One setup script"],
            ["6", "Author the `Configurator_Asset__mdt` records", "One row per part"],
            ["7", "Position the parts with the Arrange tool", "The bulk of the visual work"],
            ["8", "Add style rules for anything an attribute changes", "One row per value"],
            ["9", "Assign the flow, refresh the decision table, verify", "Ten minutes plus a wait"],
        ],
        widths=[0.5, 4.0, 2.19],
        caption="The shape of the job.",
    )

    # ---------------------------------------------------------------- 2.1
    doc.h2("2.1  Before you start: what to collect")
    doc.p("Get all of this before authoring anything. Missing items are the usual cause of rework.")
    doc.table(
        ["Input", "Why it is needed", "If it is missing"],
        [
            ["A 3D model of the base product",
             "The thing everything else attaches to or sits inside.",
             "Nothing can be rendered. This one is not optional."],
            ["A 3D model per optional part",
             "Each add-on is placed and shown independently.",
             "Author the part anyway; the viewer draws labelled placeholder geometry rather than "
             "failing."],
            ["Part numbers for every piece",
             "The product code is the join between Salesforce and the 3D metadata.",
             "Invent codes and record that you did. A fabricated part number looks real on a quote, "
             "so it must be visibly yours."],
            ["A price per piece",
             "Each component is separately priced and separately quoted.",
             "Use round placeholders and flag them. Never ship a plausible-looking wrong price."],
            ["The option structure",
             "Which parts group together, and how many of each group may be chosen.",
             "Ask. Guessing produces groups that do not match how the product is actually sold."],
            ["The genuine constraints",
             "Real rules - capacity limits, mutually exclusive fittings, mandatory pairings.",
             "The configuration will allow combinations that cannot be built."],
            ["Colour, finish and size options",
             "These become attributes, not components.",
             "The product will be configurable but visually static."],
        ],
        widths=[1.5, 2.6, 2.59],
        caption="The input checklist.",
    )

    # ---------------------------------------------------------------- 2.2
    doc.h2("2.2  3D model requirements")
    doc.p(
        "This section is the specification to hand to whoever supplies the models. Following it "
        "makes the rest of the job mechanical; not following it makes every part need manual "
        "correction.")

    doc.h3("Format and units")
    doc.table(
        ["Requirement", "Value", "Why"],
        [
            ["File format", "glTF 2.0 binary, `.glb`, one file per part",
             "Single file with geometry and textures embedded. The viewer loads nothing else."],
            ["Units", "Metres", "Positions are authored in metres. A model in millimetres arrives "
                                "a thousand times too big."],
            ["Up axis", "`+Y`", "The viewer stacks and places along `+Y`. A `+Z`-up model lies on "
                                "its side."],
            ["Origin", "At the base or mounting face, centred on the footprint",
             "See the placement rule below. A consistent origin convention is the single biggest "
             "time-saver in the whole process."],
            ["File size", "Under 5 MB hard limit; aim for under 2 MB",
             "Static resource limit. Large files also make the first render visibly slow."],
            ["Textures", "Avoid where possible; prefer flat colours or vertex colours",
             "Schematic geometry loads instantly and reads clearly at configurator size. Photoreal "
             "texturing costs file size and buys little at this scale."],
            ["Materials", "Every mesh must have a material, or a `COLOR_0` vertex-colour attribute",
             "A file with no materials array gets a fully-metallic default which renders black. The "
             "viewer clamps this, but authoring it correctly is better."],
        ],
        widths=[1.25, 2.15, 3.29],
        caption="Model format specification.",
    )

    doc.h3("If the models arrive in another format")
    doc.p(
        "None of these is a blocker. Each needs one conversion pass before the file is usable, which "
        "is free and takes minutes per part. Do it before anything else in section 2.3.")
    doc.table(
        ["Supplied as", "What has to happen"],
        [
            ["`.fbx`  `.obj`  `.dae`  `.3ds`  `.blend`  `.max`",
             "Convert to `.glb`. Blender opens all of these: File - Export - glTF 2.0, format "
             "'glTF Binary (.glb)'."],
            ["`.stl`  `.step`  `.iges`  (engineering / CAD)",
             "Convert **and simplify**. Raw CAD carries hundreds of times more geometry than a web "
             "model needs and will exceed the 5 MB limit without a decimation pass."],
            ["`.usdz`  (Apple AR)",
             "Not read by the viewer. `Usdz_Asset_URL__c` reserves it for iOS AR Quick Look, which "
             "is not built yet."],
            ["One file containing the whole assembled product",
             "Split into one file per part first. The configurator assembles the product, so a "
             "pre-assembled model cannot be configured."],
            ["A link to a model hosted online",
             "Download it and deploy it as a static resource. Demos must run with no internet "
             "dependency."],
        ],
        widths=[2.40, 4.29],
        caption="Converting a supplied model to the format the viewer loads.",
    )

    doc.callout(
        "trap",
        "A position places the part's base centre, not its origin",
        "The viewer rotates the object, measures its bounding box, and places the footprint centre "
        "and underside at the authored coordinate. So a part of width `w` mounted against a panel "
        "at `x = p` sits at `x = p + w/2`, and the `y` value is simply the height you want it to "
        "rest at. A 180-degree turn about Y therefore does not move a part at all; it only changes "
        "which way it faces.")

    doc.h3("How the model should be split")
    doc.bullets([
        "**One file per configurable piece.** Anything a customer can choose to have or not have "
        "must be its own file. A part baked into the base model can never be made optional, and "
        "extracting it later means rebuilding the base model.",
        "**The base product is its own file** and contains only what is always present.",
        "**Do not model alternatives as separate parts of one file.** Three sizes of the same "
        "component are three files, chosen by an attribute (see 2.4).",
        "**No named anchor or empty nodes are needed.** Placement comes from metadata, so a model "
        "downloaded or supplied without any configurator-specific preparation is usable as-is. "
        "This is deliberate: requiring named anchors would rule out most real-world assets.",
    ])

    doc.h3("Mesh naming")
    doc.p(
        "Mesh names matter for one reason: a colour rule can be limited to named meshes inside a "
        "model, so a multi-coloured product can have one part recoloured without repainting the "
        "whole thing. That needs names that are stable and pattern-friendly.")
    doc.bullets([
        "Use lowercase, descriptive, structured names: `end_panel_left`, `end_panel_right`, "
        "`bumper_front`, `drawer_pull_3`.",
        "Number repeated elements consistently so a wildcard reaches all of them: `drawer_pull_*`.",
        "Keep names stable across versions of a model. Renaming a mesh silently breaks every colour "
        "rule that targeted it, with no error.",
        "List the names in any file with the inspection tool: `node scripts/tools/inspect-glb.mjs "
        "path/to/model.glb`.",
    ])

    doc.h3("Things that go wrong in supplied models")
    doc.table(
        ["Symptom on screen", "Cause in the file", "Fix"],
        [
            ["The model renders black",
             "No `materials` array; the loader substitutes a fully metallic material, which has no "
             "diffuse term and nothing to reflect.",
             "Add materials, or rely on the viewer's clamp. Either way check it, do not assume the "
             "model is bad."],
            ["Surfaces shimmer or flicker as the camera moves",
             "Two solids occupy the same space with exactly coincident faces, so the renderer picks "
             "a winner per pixel per frame.",
             "Trim one solid so it stops at the other. Measure the model before blaming the "
             "renderer."],
            ["A colour rule repaints more than intended",
             "Several meshes share one vertex-colour buffer, so an in-place edit aliases across "
             "all of them.",
             "Give each recoloured mesh its own colour buffer, or target with mesh names instead."],
            ["A part sits half inside another",
             "Positions were authored against the origin rather than the base centre, or two parts "
             "were given the same mounting position.",
             "Re-place with the Arrange tool, and make co-located alternatives an attribute rather "
             "than sibling components."],
            ["A part floats or sinks",
             "The origin sits somewhere other than the base. Origins are inconsistent even within "
             "one supplied set.",
             "Compute offsets from the reported minimum and maximum bounds, never from the size "
             "alone."],
        ],
        widths=[1.6, 2.6, 2.49],
        caption="Common model defects and what they look like.",
    )

    doc.h3("The specification to send a supplier")
    doc.p("Copy this verbatim into the request.")
    doc.code("""
3D MODEL REQUIREMENTS

Format      glTF 2.0 binary (.glb), one file per part, textures embedded.
Units       Metres.
Up axis     +Y.
Origin      At the mounting face, centred on the footprint. State the convention
            used for each part if it has to differ.
Size        Under 2 MB per file where possible; 5 MB is a hard limit.
Detail      Schematic is preferred over photoreal. Correct dimensions and correct
            proportions matter; surface detail does not.
Materials   Every mesh must carry a material or vertex colours. Do not export a
            file with no materials array.
Meshes      Named, lowercase, structured, stable across revisions. Number repeated
            elements consistently, e.g. end_panel_left, bumper_front, pull_1..pull_10.
Split       Anything that is optional on the real product must be a separate file.
            The base model contains only what is always present.
Variants    Alternative sizes or styles of one part are separate files with the
            same origin convention, so they are interchangeable in place.

ALSO SUPPLY
- Overall dimensions of each part, for cross-checking.
- The manufacturer part number for each part.
- Which face or position each accessory mounts to.
- Any combinations that are not allowed.
""")

    # ---------------------------------------------------------------- 2.3
    doc.h2("2.3  Step 1: prepare and deploy the models")
    doc.p("Inspect every file before authoring anything against it.")
    doc.code("""
node scripts/tools/inspect-glb.mjs force-app/main/default/staticresources/myPart.glb
""")
    doc.p(
        "This reports the node names and the bounding box in scene space, which is the number that "
        "matters: a mesh's own accessor bounds are in local space, and any node between it and the "
        "scene root may move or scale it. Reading local bounds produces positions that put parts in "
        "mid-air.")

    doc.p("Deploy each model as its own static resource. One file, one resource.")
    doc.code("""
force-app/main/default/staticresources/
  myBaseProduct.glb
  myBaseProduct.resource-meta.xml
  myPartAlpha.glb
  myPartAlpha.resource-meta.xml
""")
    doc.p("The resource metadata is the same for every model:")
    doc.code("""
<?xml version="1.0" encoding="UTF-8"?>
<StaticResource xmlns="http://soap.sforce.com/2006/04/metadata">
    <cacheControl>Public</cacheControl>
    <contentType>model/gltf-binary</contentType>
    <description>Base product model.</description>
</StaticResource>
""")
    doc.callout(
        "warn",
        "cacheControl must be Public",
        "The guest showroom cannot load a Private resource. `StaticResource.Description` is capped "
        "at 255 characters and a longer one fails the deploy.")
    doc.p("Deploy them:")
    doc.code("""
sf project deploy start --source-dir force-app/main/default/staticresources
""")

    # ---------------------------------------------------------------- 2.4
    doc.h2("2.4  Step 2: decide the structure")
    doc.p(
        "This is the decision that determines whether the configuration is correct, and it is worth "
        "more care than any other step. Everything a customer chooses is either a **component** or "
        "an **attribute**.")

    doc.table(
        ["", "Component", "Attribute"],
        [
            ["What it is", "A separate thing that is added to the product",
             "A choice about something that is already there"],
            ["Reaches the quote as", "Its own priced quote line", "A value on an existing line"],
            ["Priced", "Yes, independently", "No, unless attribute-based pricing is configured"],
            ["Has a part number", "Yes, its own product", "Only if you put one in the value text"],
            ["Typical examples", "An accessory, a module, a mounting bracket, an additional tray",
             "Colour, finish, size, capacity, layout, orientation"],
            ["In the viewer", "Appears or disappears", "Changes an existing part's colour, model or "
                                                       "position"],
        ],
        widths=[1.25, 2.72, 2.72],
        caption="Component or attribute.",
    )

    doc.callout(
        "rule",
        "The test: can one real configuration contain two of them at once?",
        "If yes, they are components. If no, and they would render in the same physical place, they "
        "are one component with an attribute. The tell for a size variant is exactly that: all the "
        "variants occupy the same position, because there is only one position.")

    doc.h3("Why this matters more than it looks")
    doc.bullets([
        "**A maximum count is not enforced.** A group set to allow one product still lets a rep "
        "tick three, and they will all render stacked in the same place. Do not rely on a "
        "maximum-of-one group to keep co-located alternatives apart. Collapsing them into an "
        "attribute makes the exclusivity structural, which is the only version that holds.",
        "**Collapsing loses prices.** One product carries one price, so folding three sizes into an "
        "attribute collapses three prices into one. Preserve the part numbers by putting them in "
        "the picklist value text, and either accept the single price or configure attribute-based "
        "pricing, which is real pricing configuration rather than a metadata edit.",
        "**Not every group of similar things is a variant.** If a real configuration can legitimately "
        "contain two of them, they are independent components, however alike they look in a list.",
    ])

    doc.h3("Where an attribute belongs")
    doc.callout(
        "rule",
        "An attribute belongs to the product it describes",
        "A component's own attribute goes on the component, not on the bundle. Put a component's "
        "size attribute on the bundle and it shows unconditionally, offering a size for something "
        "the customer has not added. The practical test: if the attribute would be meaningless when "
        "the component is absent, it belongs to that component. Product-level things - lock type, "
        "casters, overall colour - stay on the bundle.")
    doc.bullets([
        "A component that owns an attribute must be marked configurable "
        "(`ConfigureDuringSale = 'Allowed'`), or its picklist renders greyed out and unchangeable "
        "with no error to explain why.",
        "Give a component **its own** classification carrying only its own attributes. Do not let a "
        "component share the bundle's classification: every attribute on that classification is "
        "instantiated onto every line based on it, so each component gets a frozen copy of all the "
        "parent's attributes.",
        "**Only one attribute may own a target's geometry.** If an attribute swaps a part's model, "
        "no second attribute can also swap that same part's model.",
    ])

    doc.h3("Worked structure")
    doc.p("A generic example of what the decision produces.")
    doc.code("""
BUNDLE            My Configurable Unit            (Product2.Type = 'Bundle')
  |
  +- GROUP  Frame            [1..1]   exactly one, structurally
  |     +- Frame, small
  |     +- Frame, large
  |
  +- GROUP  Accessories      [0..6]   freely chosen, each separately priced
  |     +- Accessory A
  |     +- Accessory B
  |     +- Accessory C          <- carries its own SIZE attribute
  |
  +- GROUP  Handles          [0..2]   expresses none / left / right / both
        +- Handle, left
        +- Handle, right

  ATTRIBUTES ON THE BUNDLE     Colour, Lock type
  ATTRIBUTES ON A COMPONENT    Accessory C: Size (small / medium / large)
""")
    doc.p(
        "Note the Handles group. A two-slot group expresses none, left, right and both structurally, "
        "so 'both' needs no special case and each handle reaches the quote as its own priced line. "
        "That is usually better than a four-value picklist.")

    # ---------------------------------------------------------------- 2.5
    doc.h2("2.5  Step 3: create the products")
    doc.p(
        "Product records are **data, not deployable metadata**. They are created by anonymous Apex "
        "scripts kept under `data/demo/<family>/`, which is the only record of them. Write them "
        "idempotently - guard every insert with a lookup - so a re-run is safe.")

    doc.callout(
        "warn",
        "Three independent settings, and all three fail silently",
        "A product needs all of these before it will work end to end, and missing any one produces "
        "a different confusing symptom rather than an error. **Sellable:** a `PricebookEntry` and a "
        "`ProductSellingModelOption`. **Findable:** a `ProductCategoryProduct` link, or it never "
        "appears in Add Products however correct everything else is. **Configurable:** "
        "`ConfigureDuringSale = 'Allowed'`, or the Configure action does not appear at all.")

    doc.callout(
        "rule",
        "Link the bundle to a category, never its components",
        "Catalog membership is what makes a product browsable in Add Products. A component is "
        "chosen inside the configurator and must never be browsable, or a rep can add one directly "
        "and produce a loose quote line belonging to no product. Catalog membership drives nothing "
        "else, so removing a component's link is safe.")

    doc.h3("Object graph, in creation order")
    doc.table(
        ["#", "Object", "One per", "Notes"],
        [
            ["1", "`Product2`", "part, plus the bundle",
             "`Type = 'Bundle'` on the bundle; leave `Type` **blank** on simple products. There is "
             "no 'Simple' value."],
            ["2", "`PricebookEntry`", "product", "On the standard price book, `IsActive = true`."],
            ["3", "`ProductSellingModelOption`", "product",
             "The product field is `Product2Id`, not `ProductId`."],
            ["4", "`ProductCategoryProduct`", "**bundle only**",
             "Only `ProductCategoryId` and `ProductId` are settable; the rest is computed."],
            ["5", "`ProductComponentGroup`", "group on the bundle",
             "`MinBundleComponents` / `MaxBundleComponents`. `Code` is unique **org-wide**, so "
             "prefix it per family."],
            ["6", "`ProductRelatedComponent`", "component in a group",
             "Requires `ProductRelationshipTypeId`. See the trap table below."],
            ["7", "`ProductClassification`", "product that owns attributes",
             "`Code` required, `Status = 'Active'`. Referenced from `Product2.BasedOnId`."],
            ["8", "`AttributeDefinition` and picklists", "attribute", "See 2.6."],
            ["9", "`ProductClassificationAttr`", "attribute on a classification",
             "Carries `DisplayType`, `Sequence`, `IsRequired`, `Status`."],
            ["10", "`ProductAttributeDefinition`", "attribute on a product",
             "Its `AttributeDefinitionId` must equal the one on the classification attribute it "
             "points at. **This is where the default value must be set.**"],
            ["11", "`ProductConfigFlowAssignment`", "configurable bundle",
             "`AssignmentType = 'PrimaryConfiguratorFlow'`. Can target a classification instead of "
             "a single product."],
        ],
        widths=[0.45, 1.85, 1.15, 3.24],
        caption="The records a product needs, in order.",
    )

    doc.h3("Traps, each a hard failure")
    doc.table(
        ["Where", "What happens", "What to do"],
        [
            ["`Product2.Type`",
             "Createable but **not updateable**. An existing non-bundle product can never be "
             "converted.",
             "Create the bundle as a bundle. To fix one that is not, retire it and create a "
             "replacement."],
            ["`ProductRelatedComponent`",
             "`ParentSellingModelId` and `ChildSellingModelId` are both rejected for configurable "
             "bundles. `MinQuantity = 0` fails with 'Enter a positive number'. "
             "`ProductRelationshipTypeId` is required and not defaulted.",
             "Omit both selling model fields; use the standard 'Bundle to Bundle Component "
             "Relationship' type; keep `MinQuantity` at 1 or more."],
            ["Fixed-quantity components",
             "`MinQuantity` is rejected once quantity is not editable, which is the exact opposite "
             "of the constraint that applies while it is editable.",
             "Set `Quantity` only and omit `Min`/`MaxQuantity`. When locking an existing one, null "
             "both in the same update as `IsQuantityEditable = false`."],
            ["A `[1..1]` group",
             "Warns on open until something is selected, greeting the rep with a fault they did not "
             "cause and leaving the canvas empty.",
             "Set `IsDefaultComponent = true` on the sensible default. Do not relax the group to "
             "`[0..1]` to silence it - that makes a product with no frame a legal configuration."],
            ["`ProductComponentGroup.Code`",
             "Unique **org-wide**. A second bundle with an 'Accessories' group fails as a duplicate.",
             "Prefix every group code per family. The group **Name** can stay the plain word, and "
             "should, because it has to match `Step_Key__c`."],
            ["`Quote.AccountId`",
             "Not writeable. A quote takes its account from an opportunity.",
             "Build Account, then Opportunity, then Quote."],
            ["`QuoteLineItem.ParentQuoteLineItemId`",
             "Not createable and not updateable by anyone - not Apex, not tests, not the REST API. "
             "Revenue Cloud populates it itself.",
             "Never try to write it. Bundle structure in a test can only be built in memory."],
            ["Anonymous Apex",
             "Rolls back entirely on an uncaught exception, so a partly-failed script leaves nothing "
             "behind and the real cause is hidden behind a later null reference. It also cannot do "
             "DML and then a callout in one script.",
             "Re-run freely, and split writing scripts from calling-out scripts. Read the script's "
             "own output rather than inferring success."],
            ["Apex local variable names",
             "Identifiers are case-insensitive, so a local named `json`, `list`, `date` or `string` "
             "shadows the built-in type and produces a compile error pointing somewhere else "
             "entirely.",
             "Never name a local after a built-in type or class."],
        ],
        widths=[1.6, 2.6, 2.49],
        caption="Product creation traps.",
    )

    # ---------------------------------------------------------------- 2.6
    doc.h2("2.6  Step 4: create the attributes")
    doc.p("Only needed if the product has choices that change a part rather than add one.")
    doc.code("""
AttributeDefinition            the attribute itself, e.g. Code = MY_FINISH
   |
   +- AttributePicklist        the list of values      (DataType = 'Text')
        +- AttributePicklistValue   one per value      (Status = 'Active', Code required)

ProductClassification          groups attributes; referenced by Product2.BasedOnId
   |
   +- ProductClassificationAttr     the attribute on the classification
        +- ProductAttributeDefinition   the attribute on the product  <- default goes HERE
""")

    doc.table(
        ["Trap", "Detail"],
        [
            ["`AttributePicklist.DataType` has no `Picklist` value",
             "It types the values in the list: `Boolean | Date | Datetime | Number | Text | "
             "Currency | Percent`. A picklist of labels is **`Text`**. "
             "`AttributeDefinition.DataType` does have `Picklist`, which is what makes the mistake "
             "natural."],
            ["`DisplayType` has no `Picklist` either",
             "It is `ComboBox | Text | RadioButton | CheckBox | Toggle | Number | Date | Datetime | "
             "Slider`. A dropdown is **`ComboBox`**."],
            ["`Code` is required on both picklist objects",
             "The error names only the field, never the object: 'Required fields are missing: "
             "[Code]'."],
            ["`AttributePicklistValue.Code` is unique **org-wide**",
             "An unprefixed value collides with the same value on an unrelated product. Prefix per "
             "family."],
            ["Five of these objects have a required, directly-settable `Name`",
             "`AttributeDefinition`, `AttributePicklist`, `AttributePicklistValue`, "
             "`ProductClassificationAttr` and `ProductAttributeDefinition` all fail with "
             "`REQUIRED_FIELD_MISSING: [Name]` until it is supplied. Do not assume a junction "
             "object auto-numbers."],
            ["Values default to `Draft`",
             "Draft values are selectable and preview correctly, then fail on quote save. Set "
             "`Status = 'Active'` at insert time; fixing it afterwards is harder."],
            ["Only `ProductAttributeDefinition.DefaultValue` produces a default",
             "There are four places a default can be written and the other three do nothing: "
             "`AttributePicklistValue.IsDefault`, `AttributeDefinition.DefaultValue` and "
             "`ProductClassificationAttr.DefaultValue` are all ignored. The value must name an "
             "**Active** picklist value or it is rejected."],
        ],
        widths=[2.15, 4.54],
        caption="Attribute creation traps.",
    )

    # ---------------------------------------------------------------- 2.7
    doc.h2("2.7  Step 5: author the viewer metadata")
    doc.p(
        "One custom metadata type describes the whole 3D model: `Configurator_Asset__mdt`. Every "
        "record belonging to one product shares a `Product_Family__c`, which you invent. There are "
        "two kinds of row, told apart by `Record_Type__c`.")

    doc.table(
        ["Row kind", "Answers", "How many"],
        [
            ["**Part**", "What pieces exist, and where each one normally sits",
             "One for the base product, one per optional piece"],
            ["**Style Rule**", "What an attribute changes when set to a value: recolour a target, "
                               "swap its model, or move it",
             "One per attribute value that changes something"],
        ],
        widths=[1.0, 4.19, 1.5],
        caption="The two row kinds.",
    )

    doc.h3("The base product row")
    doc.p("Exactly one per family, with **Is Base Product** ticked. It carries the family settings.")
    doc.table(
        ["Field", "Value"],
        [
            ["`Product_Family__c`", "Your invented family name, e.g. `Acme_Unit`"],
            ["`Record_Type__c`", "`Part`"],
            ["`Is_Frame__c`", "Ticked"],
            ["`Option_Code__c`", "**Must equal the bundle product's own `ProductCode`.** This match "
                                 "is how the flow finds this metadata from the product being "
                                 "configured."],
            ["`Mode__c`", "`attach` for parts at authored coordinates, `slot` for parts that stack "
                          "into numbered bays"],
            ["`Model_Asset_URL__c`", "The static resource name of the base model"],
            ["`Slot_Size__c`", "Slot mode only: total bay capacity"],
            ["`Sku_Template__c`", "Optional. See 2.9."],
        ],
        widths=[1.7, 4.99],
        caption="The base product row.",
    )

    doc.h3("A part row")
    doc.table(
        ["Field", "Value"],
        [
            ["`Product_Family__c`", "The same family value"],
            ["`Record_Type__c`", "`Part`"],
            ["`Option_Code__c`", "The `ProductCode` of this piece"],
            ["`Step_Key__c`", "The component group name this piece belongs to. Must match the "
                              "group's Name on the bundle."],
            ["`Model_Asset_URL__c`", "The static resource name of this piece's model"],
            ["`Position__c`", "`x,y,z` in metres. From the Arrange tool, not typed by hand."],
            ["`Rotation__c`", "`x,y,z` in degrees. Blank for none."],
            ["`Slot_Size__c`", "Slot mode only: how many bays this piece consumes"],
            ["`Sequence__c`", "Display order. Leave gaps: 10, 20, 30."],
        ],
        widths=[1.7, 4.99],
        caption="A part row.",
    )

    doc.h3("Record file format")
    doc.p("A custom metadata record is one XML file under `force-app/main/default/customMetadata/`, "
          "named `Configurator_Asset.<DeveloperName>.md-meta.xml`.")
    doc.code("""
<?xml version="1.0" encoding="UTF-8"?>
<CustomMetadata xmlns="http://soap.sforce.com/2006/04/metadata"
                xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
                xmlns:xsd="http://www.w3.org/2001/XMLSchema">
    <label>Accessory A</label>
    <protected>false</protected>
    <values><field>Product_Family__c</field><value xsi:type="xsd:string">Acme_Unit</value></values>
    <values><field>Record_Type__c</field><value xsi:type="xsd:string">Part</value></values>
    <values><field>Option_Code__c</field><value xsi:type="xsd:string">ACME-ACC-A</value></values>
    <values><field>Step_Key__c</field><value xsi:type="xsd:string">Accessories</value></values>
    <values><field>Model_Asset_URL__c</field><value xsi:type="xsd:string">acmeAccA</value></values>
    <values><field>Position__c</field><value xsi:type="xsd:string">0.34,0.39,-0.28</value></values>
    <values><field>Is_Frame__c</field><value xsi:type="xsd:boolean">false</value></values>
    <values><field>Sequence__c</field><value xsi:type="xsd:double">20.0</value></values>
</CustomMetadata>
""")
    doc.callout(
        "trap",
        "Three namespace declarations, not two",
        "`xmlns` and `xmlns:xsi` alone are enough for object and field deploys, but a custom "
        "metadata **record** additionally needs `xmlns:xsd`. Omit it and the deploy fails with an "
        "opaque `UNKNOWN_EXCEPTION` and no useful message, reproducing identically on retry, which "
        "is easy to mistake for a platform glitch.")

    doc.table(
        ["Limit or trap", "Detail"],
        [
            ["`label` is capped at 40 characters", "A longer one fails the deploy with 'Value too "
                                                   "long for field: MasterLabel'."],
            ["`DeveloperName` is capped at 40 characters too",
             "Same failure, different field name, and it rolls back the whole deploy."],
            ["`DeveloperName` is case-insensitive unique", "And so is a Windows filename. A record "
                                                           "that quietly fails to appear is a name "
                                                           "collision before it is anything else."],
            ["A deploy never deletes records it omits",
             "Migrating records between types leaves the old ones live and contributing. Delete "
             "them explicitly."],
            ["A new field must be added to the query too",
             "`ProductConfigProvider` selects an explicit field list. Adding a field without adding "
             "it there fails at runtime, not at compile time."],
        ],
        widths=[2.15, 4.54],
        caption="Metadata authoring limits.",
    )

    # ---------------------------------------------------------------- 2.8
    doc.h2("2.8  Step 6: position the parts")
    doc.p(
        "Do not type coordinates. Every model has its origin somewhere different, so a hand-authored "
        "position is a guess that has to be corrected by deploying and looking. The Arrange tool "
        "removes the loop.")

    doc.bullets([
        "Tick **Enable Placement Mode** on the `Configurator_Admin__c` custom setting for your user "
        "or profile. The Arrange controls are hidden for everyone else, so a rep never sees them.",
        "Open a real Configure session on the product.",
        "Open the gear menu in the viewer header and choose **Arrange**.",
        "Drag a part. It drops onto whatever surface is under the cursor, so pointing at the base "
        "product rests it on the base product, and pointing at another part rests it on that part. "
        "This works from any camera angle; the Top, Front and Side presets are a convenience, not a "
        "required three-pass ritual.",
        "Open **Coordinates**. Each row shows the value and names the exact metadata record and "
        "fields to paste it into, via the help icon.",
        "Copy each row, paste into the metadata record's `Position__c` and `Rotation__c`, and "
        "deploy.",
    ])

    doc.callout(
        "warn",
        "Treat the org as authoritative for anything Arrange writes",
        "Positions tuned in the org and not written back to the repository will be silently "
        "reverted by the next full deploy. Write them back promptly, and when in doubt read the "
        "org's values rather than the repository's.")

    doc.p(
        "For a product with many parts it is worth writing a verifier: a script that applies the "
        "viewer's placement arithmetic to the real model bounds and fails on any pair of parts whose "
        "boxes intersect. Reading the deployed metadata means it cannot drift from what the org "
        "actually renders. There are two working examples under `scripts/tools/`.")

    # ---------------------------------------------------------------- 2.9
    doc.h2("2.9  Step 7: style rules")
    doc.p(
        "A style rule says: when this attribute is set to this value, change this target. It can "
        "recolour it, replace its model, move it, or any combination.")

    doc.table(
        ["Field", "Value"],
        [
            ["`Record_Type__c`", "`Style Rule`"],
            ["`Attribute_Code__c`", "The `AttributeDefinition.Code` that triggers it. The portable "
                                    "code, never the org-specific id - the id is resolved at "
                                    "runtime, so the same record deploys to any org."],
            ["`Attribute_Value__c`", "The value exactly as it appears in the picklist. Write the "
                                     "readable text; the picklist value id is resolved at runtime."],
            ["`Target__c`", "What it applies to: `frame` for the base product, an Option Code for "
                            "one part, or a component group name for a whole group. Resolved "
                            "most-specific-first, so an Option Code beats a group."],
            ["`Target_Node__c`", "Optional. Limits a colour change to named meshes inside the "
                                 "target. `|` alternates, `*` wildcards: `end_panel_*|bumper`. "
                                 "Blank repaints the whole target."],
            ["`Color_Hex__c`", "A hex colour including the hash."],
            ["`Model_Asset_URL__c`", "Replaces the target's model while this value is selected."],
            ["`Position__c` / `Rotation__c`", "Moves or turns the target while this value is "
                                              "selected."],
        ],
        widths=[1.7, 4.99],
        caption="A style rule row.",
    )

    doc.callout(
        "trap",
        "A blank Target Node is a standing liability",
        "Blank means 'repaint everything in the target', which stays correct only while the target "
        "stays single-purpose. The moment geometry is added to that part - a tray gains a drawer "
        "around it - the rule paints the new geometry too. Whenever a part's model gains anything, "
        "re-check every colour rule that targets it.")

    doc.callout(
        "trap",
        "Moving geometry out of the base model breaks every rule that painted it",
        "When a part is extracted from the base model into its own component, its meshes stop "
        "scoping to `frame` and start scoping to that component's option code and group. No "
        "frame-targeted rule can reach them any more, however the node pattern is written. The "
        "symptom is one part keeping its factory colour while everything else recolours. Add a rule "
        "per new target.")

    doc.h3("Two independent controls over one part")
    doc.p(
        "The pattern most real configurators need: a component is selected or cleared by the rep, "
        "and a separate attribute decides which model that selection renders. Target the style rule "
        "at the **option code** so a group-mate is never also restyled. The hotspot never cycles "
        "variants; that is the attribute's job.")

    # ---------------------------------------------------------------- 2.10
    doc.h2("2.10  Step 8: composing a part number (optional)")
    doc.p(
        "For manufacturers whose part number is the configuration, put a template on the base "
        "product row.")
    doc.code("""
Sku_Template__c = ACME{SIZE}{TYPE}-{COLOUR}-{LOCK}
""")
    doc.bullets([
        "Each `{CODE}` names an `AttributeDefinition.Code` and is replaced by that attribute's "
        "value, resolved across the root line **and its component lines**.",
        "A token may list alternatives - `{LAYOUT_A|LAYOUT_B}` takes the first that resolves - for "
        "when one segment is supplied by a different attribute in different configurations.",
        "An unresolved placeholder becomes `?`, so a part-built configuration is visibly "
        "incomplete. Dropping the segment instead would produce something that looks like a real "
        "part number and is not.",
        "Blank keeps the default: the root product code followed by its component codes.",
    ])

    # ---------------------------------------------------------------- 2.11
    doc.h2("2.11  Step 9: wire it up")
    doc.bullets([
        "Deploy the static resources and custom metadata records.",
        "Run the product setup scripts against the target org.",
        "Create the `ProductConfigFlowAssignment` row pointing the bundle at the configurator flow. "
        "One flow serves every product, so there is no flow clone to make. The assignment can "
        "target a classification instead of a single product, so a family of similar bundles needs "
        "one row between them.",
        "**Setup, Decision Tables, `Price_Book_Entry_Decision_Table_v2`, Refresh.** Every new "
        "product needs this. There is no API for it; both plausible routes return 404. Until it "
        "runs, configuring returns 'We couldn't retrieve the product and price information'.",
    ])
    doc.callout(
        "warn",
        "The refresh is rate-limited and slow",
        "Twenty refreshes an hour, each taking minutes. Plan for it, and never leave it until the "
        "morning of a demo.")

    # ---------------------------------------------------------------- 2.12
    doc.h2("2.12  Step 10: verify")
    doc.bullets([
        "Add the bundle to a quote and press **Configure**. The 3D panel should render the base "
        "product immediately.",
        "Check that every attribute shows its default value rather than a blank.",
        "Tick each component in the standard option groups and confirm it appears in the right "
        "place, at the right size, facing the right way.",
        "Click each hotspot dot and confirm the standard panel follows.",
        "Change each attribute and confirm the model reacts.",
        "Press **Save Snapshot**, then **Save and Exit**. Check the quote lines, the "
        "`Configured_SKU__c` value and the drawing on the quote.",
        "Generate a showroom link and open it in a private window with no Salesforce session.",
    ])

    # ---------------------------------------------------------------- 2.13
    doc.h2("2.13  Troubleshooting a new product")
    doc.table(
        ["Symptom", "Almost always", "Fix"],
        [
            ["The product is not in Add Products",
             "No `ProductCategoryProduct` link.",
             "Link the bundle to a category. Price book membership is not enough."],
            ["No Configure action on the quote line",
             "`ConfigureDuringSale` is blank.",
             "Set it to `Allowed` on the bundle."],
            ["'We couldn't retrieve the product and price information'",
             "The decision table has not been refreshed since the product was created.",
             "Setup, Decision Tables, refresh, wait."],
            ["The 3D panel is empty but the configurator works",
             "No base product row for this product, or its `Option_Code__c` does not equal the "
             "bundle's `ProductCode`.",
             "Fix the code so the two match exactly."],
            ["The panel says a family could not be found",
             "The same cause. The viewer names the product and asks for a base product record "
             "rather than throwing, so the message is the diagnosis.",
             "Author the base product row, or correct its option code."],
            ["A part renders as a placeholder box",
             "The model failed to load: wrong static resource name, or the resource is not "
             "deployed.",
             "Check `Model_Asset_URL__c` against the deployed resource name."],
            ["A redeployed model does not appear",
             "Nothing to do with the browser. The asset URL carries a version stamp derived from "
             "the resource's modification time; if the bytes did not deploy, the URL did not change.",
             "Compare `StaticResource.BodyLength` against the local file size. That distinguishes "
             "'did not deploy' from 'deployed and something else is wrong' in seconds."],
            ["Everything stacks in one place",
             "Positions are all blank or all the same.",
             "Place each part with the Arrange tool."],
            ["A part is half inside another",
             "Two parts share a mounting position, or the position was authored against the origin "
             "rather than the base centre.",
             "Make co-located alternatives an attribute; re-place the rest."],
            ["A picklist is greyed out",
             "The component owning it is not marked configurable.",
             "`ConfigureDuringSale = 'Allowed'` on that component."],
            ["An attribute shows for something not on the product",
             "The attribute is on the bundle when it describes a component.",
             "Move it to the component, with its own classification."],
            ["Attributes open blank",
             "`ProductAttributeDefinition.DefaultValue` is not set.",
             "Set it, naming an Active picklist value."],
            ["A colour change repaints too much",
             "`Target_Node__c` is blank.",
             "Add a mesh-name pattern. Get the names from `inspect-glb.mjs`."],
            ["A quantity box that changes nothing",
             "`IsQuantityEditable = true` with min equal to max.",
             "Set it false and null both bounds in the same update."],
            ["'Your context has expired' after idling",
             "The native configurator session timed out. Not this system - it holds no session with "
             "a lifetime.",
             "Cancel and reopen Configure."],
            ["The first configure of the day takes ten seconds",
             "Revenue Cloud rebuilds its caches after any product metadata change.",
             "Warm the org: open and close one Configure session before demoing."],
        ],
        widths=[1.75, 2.45, 2.49],
        caption="New-product troubleshooting.",
    )

    # ---------------------------------------------------------------- 2.14
    doc.h2("2.14  Checklist")
    doc.table(
        ["", "Step"],
        [
            ["[  ]", "Models inspected, one `.glb` per configurable piece, metres, +Y up"],
            ["[  ]", "Static resources deployed, `cacheControl = Public`"],
            ["[  ]", "Structure decided: what is a component, what is an attribute"],
            ["[  ]", "`Product2` records created, bundle typed as `Bundle`"],
            ["[  ]", "`PricebookEntry` and `ProductSellingModelOption` for every product"],
            ["[  ]", "`ProductCategoryProduct` for the **bundle only**"],
            ["[  ]", "`ConfigureDuringSale = 'Allowed'` on the bundle, and on any component that "
                     "owns an attribute"],
            ["[  ]", "Component groups with correct min and max, family-prefixed codes"],
            ["[  ]", "`ProductRelatedComponent` for every component; `IsDefaultComponent` on any "
                     "`[1..1]` group"],
            ["[  ]", "Attributes created, values Active, `ProductAttributeDefinition.DefaultValue` "
                     "set"],
            ["[  ]", "Base product metadata row, `Option_Code__c` equal to the bundle's "
                     "`ProductCode`"],
            ["[  ]", "One part row per piece, with `Step_Key__c` matching the group name"],
            ["[  ]", "Positions set from the Arrange tool and written back to the repository"],
            ["[  ]", "Style rules for every attribute value that changes something"],
            ["[  ]", "`ProductConfigFlowAssignment` created"],
            ["[  ]", "Decision table refreshed"],
            ["[  ]", "End-to-end verification passed, including a guest showroom link"],
        ],
        widths=[0.45, 6.24], font_size=9,
        caption="Product onboarding checklist.",
    )


# ------------------------------------------------------------------------------ Part 3
def part_runbook(doc):
    doc.h1("Part 3  ·  Operations runbook")

    # ---------------------------------------------------------------- 3.1
    doc.h2("3.1  The packages and the namespace")
    doc.p(
        "Mosaic is built as a second-generation package, in two forms from one set of source. They "
        "are the same code; they differ in whether a namespace is applied, which changes the API "
        "name of every component in the installed org and a handful of things the code has to "
        "resolve at run time.")
    doc.table(
        ["", "Unlocked", "Managed"],
        [
            ["Package name", "Mosaic", "Mosaic"],
            ["Namespace", "none", "`MOSAIC_3D`"],
            ["Project folder", "`IPT_Revenue_Project`", "`IPT_Revenue_Project_Managed` (a sibling: "
                                                     "`force-app`, `config` and `sfdx-project.json` "
                                                     "only)"],
            ["Dev Hub", "`PersonalOrg`", "`ipt-2`, where the namespace is linked"],
            ["Released version", "none", "**1.2.0.1** (14 September 2026, ancestor 1.1.0.1) - "
                                        "install with "
                                        "https://login.salesforce.com/packaging/installPackage.apexp"
                                        "?p0=04tak000000h6TZAAY"],
            ["Upgrade path", "Install over the previous version", "A **beta** version cannot be "
                                                                 "upgraded: uninstall, then "
                                                                 "install. Promoting a version to "
                                                                 "Released allows upgrades and "
                                                                 "locks that version."],
            ["Use it for", "Fast iteration and internal demos", "Distribution, AgentExchange, "
                                                              "anything a customer installs"],
        ],
        widths=[1.2, 2.2, 3.29],
        caption="The two packages.",
    )
    doc.p(
        "Two folders exist because `sfdx-project.json` carries the namespace for the whole project: "
        "one folder cannot build a no-namespace package and a namespaced one. **Every Apex, "
        "component or metadata change is made in both copies.** They are kept identical by file "
        "copy, and the only files that legitimately differ are the Named Credential and the "
        "permission set's principal-access entry, both described below.")

    doc.h3("What the namespace changes, and what it does not")
    doc.p(
        "The compiler qualifies every **symbol** for you: SOQL fields, class names, component "
        "imports. It never touches a **string literal**, so any string that names a packaged "
        "component has to be resolved in code. These are the ones that matter, each found by a "
        "failure in a real managed install rather than by reading documentation.")
    doc.table(
        ["Reference", "In a managed install", "How the code handles it"],
        [
            ["The Named Credential, `callout:Self_Org_API`",
             "The credential is `MOSAIC_3D__Self_Org_API`, and `callout:Self_Org_API` fails with "
             "\"the named credential might not exist\".",
             "`ConfiguratorApiService.calloutCredentialName()` is the only source of the name. "
             "Nothing else hardcodes it."],
            ["Static resource URLs",
             "A managed resource is served at `/resource/<version>/MOSAIC_3D__medCartBaseCart`, "
             "but `StaticResource.Name` comes back **plain** with the prefix in the separate "
             "`NamespacePrefix` field, while `Configurator_Asset__mdt` stores the unqualified name.",
             "`ProductConfigProvider.resolveAssetUrl` selects `NamespacePrefix` and builds "
             "`<prefix>__<name>`. Without this every model is a placeholder cube."],
            ["The Document Builder template",
             "A template that ships inside a package cannot be rendered to PDF by the server-side "
             "generator, and the standard button does not open it reliably either.",
             "The template is not packaged. It ships as a definition (`quoteDocumentTemplate`) "
             "and the setup page creates it locally, with `MOSAIC_3D:` or `c:` component names "
             "filled in. See 3.6."],
            ["`ProductConfigurationFlow.FlowIdentifier`",
             "Stays the **plain** developer name, `X3D_Configurator_Product_Config`. Revenue Cloud "
             "validates it against its own view of the flow, where the namespace is a separate "
             "property; the qualified form is rejected as \"Wrong Flow API Name\".",
             "Never qualified. A version that qualified it broke flow registration and was "
             "reverted."],
            ["Principal access in `Configurator_User`",
             "The External Credential half of the reference must be qualified by hand: "
             "`MOSAIC_3D__Self_Org_API-Self_Org_API_Principal`.",
             "This is one of the two files that differ between the folders."],
            ["`c:product3dViewer` in the flow and the setup FlexiPage",
             "Rewritten to `MOSAIC_3D:product3dViewer` by the validation build.",
             "Which is why `--skip-validation` cannot be used for the managed package: the "
             "artifact still says `c:` and the install fails."],
            ["Where the namespace itself comes from",
             "`ConfiguratorApiService.packageNamespace()` reads this package's own "
             "`ApexClass.NamespacePrefix`.",
             "Null when unlocked or unpackaged, so the same code runs in all three cases."],
        ],
        widths=[1.6, 2.7, 2.39],
        caption="Namespace resolution.",
    )
    doc.callout(
        "trap",
        "A managed Named Credential is locked in the subscriber org",
        "Managed named credentials default to developer control, so the installing administrator "
        "cannot even set the URL. The Named Credential in source therefore declares the "
        "`ManagedByNamespace` parameter with value `[\"SubscriberMode\"]`, which hands control to "
        "the subscriber. The External Credential's principal fields (client id, secret, identity "
        "provider URL) are editable regardless.")
    doc.callout(
        "warn",
        "What is packaged is what is in the repository, not what is in the org",
        "The development org has no source tracking. Anything changed in its Setup UI never "
        "reaches `force-app` unless retrieved, and the build reads `force-app`. Before any build, "
        "audit for components modified since the last retrieve, and grep `force-app` for the "
        "development org's own domain - it has leaked into the package three separate times "
        "(the Named Credential URL, the External Credential's token endpoint, and a Remote Site "
        "Setting).")

    doc.h3("Building a version")
    doc.code("""
# unlocked, from IPT_Revenue_Project
sf package version create --package Mosaic --target-dev-hub PersonalOrg --installation-key-bypass \\
   --definition-file config/project-scratch-def-shape.json --code-coverage --wait 30

# managed, from IPT_Revenue_Project_Managed
sf package version create --package Mosaic --target-dev-hub ipt-2 --installation-key-bypass \\
   --definition-file config/project-scratch-def-shape.json --code-coverage --wait 30

sf limits api display -o <DEV_HUB>      # Package2VersionCreates: remaining builds today
""")
    doc.bullets([
        "The definition file names the development org as a **source org**, so the validation "
        "scratch org is built from its Org Shape and has Revenue Cloud in it. Without the shape "
        "the build reports hundreds of errors, all one cascade from `Quote` and `QuoteLineItem` "
        "not existing. Do not fix Apex on the strength of that list.",
        "**`Validation Skipped: false`** in the output is the field that says the version is "
        "promotable. `ValidatedAsync` reads false on a synchronous build too and proves nothing.",
        "A Developer Edition Dev Hub allows **six** version creates in a rolling window, and a "
        "failed attempt counts. A day of iterating with a tester uses them all by mid-afternoon; "
        "check the limit before promising a rebuild, and prove a fix in the install org before "
        "spending one.",
        "The development org's Org Shape allowlist (Setup, Scratch Orgs) holds **one** Dev Hub "
        "id. Switching Dev Hubs means changing that id, or the build fails with `SH-0001`.",
        "A package belongs to one Dev Hub. Moving to another hub, or deleting and recreating the "
        "package to restart its version numbering, produces a new package id; orgs holding the old "
        "one uninstall and reinstall.",
        "`sfdx-project.json` uses the short alias `Mosaic`. A build still in flight when that file "
        "is edited rewrites the alias block on completion from its own copy - never edit it while "
        "a version create is running.",
        "The package's install-page name and description are package-level fields set with "
        "`sf package update`, not version fields, so a wording change there needs no new version.",
    ])

    # ---------------------------------------------------------------- 3.2
    doc.h2("3.2  What travels in the package, and what does not")
    doc.p(
        "This is the single most useful table in the runbook. Everything in the right-hand column "
        "has to be done by a human in the target org, and none of it is discoverable from the "
        "repository. The Mosaic Setup page lists exactly these, in order, and does the ones it "
        "can.")

    doc.table(
        ["Travels in the package", "Must be done by hand"],
        [
            ["All Lightning web components, including the setup page", "The External Client App, "
                                                                        "and the secrets on the "
                                                                        "External Credential. "
                                                                        "Secrets are UI-only and "
                                                                        "encrypted at rest."],
            ["All Apex classes and the trigger", "Permission set licence and permission set "
                                                 "**assignment** (the page does these)"],
            ["Custom objects, fields and the custom setting definition", "Custom setting **values** "
                                                                         "(the page does this)"],
            ["Permission sets, carrying the **Product Configurator API User** permission and the "
             "credential principal access", "All product records: products, prices, bundles, "
                                            "groups, attributes, catalog membership (the page "
                                            "loads the demo product; every other product is a "
                                            "data-loading job)"],
            ["`Configurator_Asset__mdt` and the Medical_Cart demo records",
             "The `ProductConfigurationFlow` registration record (the page creates it) and each "
             "`ProductConfigFlowAssignment`"],
            ["Static resources: models, the three.js bundle and the seed scripts",
             "The pricing data sync"],
            ["The configurator flow, `X3D_Configurator_Product_Config`",
             "The Experience Cloud site: creation, guest permission set assignment, activation and "
             "publish"],
            ["The setup page (a FlexiPage), the Mosaic app and its tab",
             "Adding the quick action and the Files related list to the Quote page layout, and "
             "the three configuration fields to the Quote Line Item and Order Product layouts"],
            ["The Create Showroom Link quick action, the Named Credential and External Credential "
             "shapes", "The Organization-Wide Email Address"],
            ["The quote document template as a **definition** (`quoteDocumentTemplate`)",
             "The Document Builder template itself: the page creates it, the administrator "
             "activates it and assigns it as the org default"],
            ["Page layouts for Mosaic's **own** objects only", "Currency Locale, if it is wrong"],
        ],
        widths=[3.0, 3.69],
        caption="Deployment boundary.",
    )
    doc.callout(
        "rule",
        "The Quote Line Item and Order Product layouts are deliberately not packaged",
        "A package that owns a layout on a standard object can fail to uninstall cleanly, and both "
        "of those are Revenue Cloud's standard objects. Only the three fields ship; adding them to "
        "the layouts is always a manual step, and the setup page names every field.")

    # ---------------------------------------------------------------- 3.3
    doc.h2("3.3  Installing into a new org, in order")
    doc.p(
        "Install the package, then open **App Launcher, Mosaic, Mosaic Setup** and work down the "
        "page. Its twelve steps are the ones below, in the same order, and each depends on the ones "
        "above it. The page checks each step against the org and shows it as done, marked "
        "complete, or still to do; a step whose state genuinely cannot be determined is reported "
        "as manual, never guessed.")
    doc.table(
        ["#", "Setup page step", "Section below"],
        [
            ["1", "Assign the Revenue Cloud permission set licences", "A"],
            ["2", "Assign the Configurator User permission set", "D"],
            ["3", "Finish the callout credentials, then Test callout", "C"],
            ["4", "Verify an organisation wide email address", "G"],
            ["5", "Publish the Virtual Showroom site", "H"],
            ["6", "Set the showroom base URL and link expiry", "E"],
            ["7", "Register the packaged configurator flow (one click)", "F"],
            ["8", "Load the demo product data (one click)", "F"],
            ["9", "Sync the pricing data after loading products", "F"],
            ["10", "Add the fields and action to the layouts", "J"],
            ["11", "Unlock Document Builder for yourself (one click)", "I"],
            ["12", "Create the quote document template (one click), then activate it as the org "
                   "default", "I"],
        ],
        widths=[0.35, 4.1, 2.24], font_size=9,
        caption="The Mosaic Setup checklist.",
    )
    doc.callout(
        "tip",
        "The page cannot see itself until two things are true",
        "A tab deployed as metadata is hidden on every profile, and a visible tab still 404s "
        "unless it lives in a Lightning app. The package carries both grants inside "
        "`Configurator_User` and the Mosaic app, so assigning that permission set is what makes "
        "the setup page reachable. If the page \"does not exist\", assign the permission set from "
        "Setup first.")

    doc.h3("A.  Platform prerequisites")
    doc.bullets([
        "Revenue Cloud Advanced enabled, with the product configurator turned on. This is a hard "
        "prerequisite: the package references Revenue Cloud objects and fields and cannot be "
        "installed without them.",
        "Create or choose an integration user. Everything below is done as that user.",
        "**Assign the permission set licences first**: `IndustriesConfiguratorPsl` and "
        "`RevenueLifecycleManagementUserPsl`. `Configurator_User` carries the **Product "
        "Configurator API User** permission (API name `HeadlessConfiguratorUser`), and assigning "
        "it without the licences fails with \"The user license doesn't allow the permission\". "
        "The setup page assigns both licences with one button.",
    ], numbered=True)
    doc.callout(
        "tip",
        "Check this first when the API returns 403",
        "The Product Configurator API User permission is a granular User Permission checkbox "
        "inside a permission set's own User Permissions tab, a different grant layer from "
        "permission sets and licences, and it does not show up when querying assignments. It was "
        "originally mistaken for an Edition and licensing wall. Query "
        "`PermissionSet.PermissionsHeadlessConfiguratorUser` to confirm it. It ships inside "
        "`Configurator_User`, so with that permission set assigned it is already granted.")

    doc.h3("B.  Install the package, or deploy the source")
    doc.p(
        "The normal route is the package install URL for the version being handed out. Installing "
        "from source is equivalent for a development org and is how the development org itself is "
        "maintained.")
    doc.code("""
# package
https://login.salesforce.com/packaging/installPackage.apexp?p0=<subscriber version id>

# source, into an org that already has Revenue Cloud
sf project deploy start -o <TARGET_ORG>
sf apex run test -o <TARGET_ORG> --code-coverage --result-format human
""")
    doc.callout(
        "warn",
        "Never deploy the credential folders to the development org",
        "In source, the Named Credential URL and the External Credential's token endpoint are "
        "placeholders (`replace-with-your-domain`), because an installing org must never be "
        "pointed at ours. The development org's live copies hold its real domain. A routine "
        "`force-app` deploy that includes `namedCredentials/` or `externalCredentials/` "
        "overwrites them and breaks every self-callout - exclude those folders, or re-enter the "
        "URLs immediately afterwards.")

    doc.h3("C.  Named Credential for the Business API")
    doc.p(
        "The Apex transport calls the org's own REST API. It must authenticate through a Named "
        "Credential: a session minted for the interactive Lightning UI is rejected by these "
        "endpoints with `INVALID_SESSION_ID`, so `UserInfo.getSessionId()` cannot be used. This "
        "never shows up in command-line testing, because those sessions are API-scoped.")
    doc.p(
        "The package ships the Named Credential `Self_Org_API` and the External Credential "
        "`Self_Org_API` with a principal, so only the secrets and the org's own URLs are entered "
        "by hand. In a managed install both appear as `MOSAIC_3D__Self_Org_API`; the code resolves "
        "that name itself (see 3.1).")
    doc.bullets([
        "**External Client App.** Setup, External Client Apps, New. Enable OAuth Settings and the "
        "\"Manage user data via APIs (api)\" scope, save, then on the **Policies** tab enable the "
        "**Client Credentials Flow** and set **Run As** to the integration user. The checkbox on "
        "the Settings tab only permits the flow; the Policies tab is where it is switched on. "
        "Manage Consumer Details gives the consumer key and secret.",
        "**External Credential.** Setup, Named Credentials, External Credentials, open the "
        "packaged `Self_Org_API`. Set the **Identity Provider URL** to "
        "`https://<your domain>.my.salesforce.com/services/oauth2/token`, then open the "
        "Principal and paste the consumer key and secret as Client ID and Client Secret.",
        "**Principal access** ships in `Configurator_User`, so assigning that permission set "
        "grants it. If the External Credential page reads \"You don't have anything associated "
        "with this principal\" for a user, that user does not have the permission set.",
        "**Named Credential.** Open the packaged `Self_Org_API` and set its URL to the org's own "
        "My Domain URL. The Identity Provider URL and this URL both come from Setup, My Domain.",
        "Press **Test callout** on the setup page. It makes one GET to `/services/data/v64.0/limits/` "
        "through the credential, which exercises the URL, the token endpoint, the secret, the "
        "app's policy and the running user's principal access in a single request, and records "
        "the step as confirmed on success. Failure returns the platform's own message.",
    ], numbered=True)
    doc.callout(
        "tip",
        "\"invalid_grant - no client credentials user enabled\"",
        "Is the token endpoint saying the External Client App's Policies tab does not have the "
        "Client Credentials Flow enabled with a Run As user. It is the most common failure on this "
        "step, and it is the Policies tab, not the Settings tab.")
    doc.callout(
        "warn",
        "The credential name is resolved, not hardcoded",
        "`ConfiguratorApiService.calloutCredentialName()` returns `Self_Org_API`, qualified with "
        "the package namespace when there is one. Every callout in the package goes through it, "
        "including the seed loader and the test button. Keep the packaged credential's name; a "
        "credential created by hand under any other name is not found.")

    doc.h3("D.  Permission sets")
    doc.table(
        ["Permission set", "Assign to", "Contains"],
        [
            ["`Configurator_User`", "Every sales user, the integration user, and whoever runs "
                                    "the setup page",
             "Apex class access, field-level security for every custom field this project adds, "
             "the Product Configurator API User permission, principal access to the packaged "
             "credential, and visibility of the Mosaic app and its Mosaic Setup tab"],
            ["`Showroom_Guest`", "The Experience site guest user",
             "Execution of `ShowroomController` and nothing else. No object or field permission of "
             "any kind."],
        ],
        widths=[1.5, 2.0, 3.19],
        caption="Permission sets.",
    )
    doc.callout(
        "trap",
        "A metadata field deploy grants no field-level security, not even to an administrator",
        "The field deploys successfully, Apex compiles against it, and then a query fails with "
        "\"No such column\" - which reads like the field does not exist rather than like a "
        "permission problem. Fields created through the Setup UI get FLS from the wizard; fields "
        "deployed as metadata get none. **Every new custom field must be added to "
        "`Configurator_User` in the same change.**")

    doc.h3("E.  Custom setting values")
    doc.p(
        "Setup page step 6 has an inline form for the organisation-level record. By hand: Setup, "
        "Custom Settings, `Configurator_Admin__c`, Manage, New at the organisation level. It "
        "comes after the site step because the value it asks for does not exist until the site "
        "is published.")
    doc.table(
        ["Field", "Set to"],
        [
            ["`Showroom_Base_URL__c`", "The Experience site's domain, e.g. "
                                       "`https://example.my.site.com` - no `/showroom`, no trailing "
                                       "slash; the path is appended in code. Unset falls back to "
                                       "the org domain, so a wrong link is visibly wrong rather "
                                       "than blank."],
            ["`Showroom_Link_Expiry_Days__c`", "Default validity for a new share link."],
            ["`Enable_Placement_Mode__c`", "Tick only for the people who author 3D positions. It "
                                           "reveals the Arrange tool."],
            ["`Completed_Manual_Steps__c`", "Maintained by the setup page's Mark as complete. "
                                            "Leave it alone."],
        ],
        widths=[1.9, 4.79],
        caption="Custom setting values.",
    )
    doc.callout(
        "trap",
        "Never use the returned record's Id as an existence test",
        "A hierarchy custom setting's `getInstance()` synthesises a record by merging the "
        "hierarchy, so `Id` is null even when a record exists and the field reads back correctly. "
        "Using `Id == null` to mean 'not configured' makes an explicitly unticked checkbox "
        "indistinguishable from an unconfigured org. Query the object directly when that "
        "distinction matters.")

    doc.h3("F.  The configurator flow, the demo product and pricing")
    doc.p(
        "The native configurator UI is a Salesforce-managed screen flow template with no component "
        "extension point; the supported pattern is to clone it. **The clone ships in the package** "
        "as `X3D_Configurator_Product_Config` (label \"3D Configurator - Product Config\"), active, "
        "with `product3dViewer` on the main screen bound to the Data Manager's `rootProductId` "
        "output. One flow serves every product, so nothing is cloned by hand and no product name "
        "is bound anywhere. A package always installs a flow as version 1; that is not a sign of "
        "stale content.")
    doc.bullets([
        "**Register the flow** (setup page step 7, one click). Revenue Cloud needs a "
        "`ProductConfigurationFlow` record whose `FlowIdentifier` is the flow's API name and "
        "whose Status is Active. It is data, so it cannot ship, but its one required value is "
        "fixed, so the page creates it. By hand: App Launcher, Product Configuration Flows, New, "
        "Flow Identifier `X3D_Configurator_Product_Config`, Active, Default unchecked. The "
        "identifier is the plain name even in a managed install.",
        "**Load the demo product data** (step 8, one click). The packaged `Medical_Cart` family "
        "needs its org data - products, bundle, component groups, attributes, picklist values, "
        "prices, catalog membership, and the `ProductConfigFlowAssignment` pointing at the "
        "registration record above, which is why registration comes first. The button runs the "
        "seed scripts in order through the callout credentials, each as its own transaction, "
        "and every script is idempotent, so pressing it again is safe and a failed run resumes "
        "from the top without redoing anything.",
        "**Sync the pricing data** (step 9). Setup, Salesforce Pricing Setup, Sync Pricing Data. "
        "Until this runs, `configure` on a new product answers \"We couldn't retrieve the product "
        "and price information\". There is no API for it. The per-table alternative is Setup, "
        "Decision Tables, `Price_Book_Entry_Decision_Table_v2`, Refresh.",
        "For every further product: create the bundle, author the metadata (Part 2), and add one "
        "`ProductConfigFlowAssignment` row for the product or its classification. No flow clone.",
    ], numbered=True)
    doc.callout(
        "warn",
        "Do not delete or unwire the Data Manager",
        "If the flow is ever edited, keep the Data Manager, Attributes Panel, Transaction Header, "
        "Pricing Summary and Footer. The Data Manager maps configuration data between the UI and "
        "the context definition, and the flow stops working without it in ways that are hard to "
        "attribute. Leave the viewer's experimental native context input blank.")
    doc.callout(
        "rule",
        "Seed scripts carry no record ids",
        "The demo loader once hardcoded five ids from the development org and would have failed "
        "in every other org. Every lookup is now by a property that is the same everywhere: the "
        "standard price book by `IsStandard`, the selling model by type and status, the flow by "
        "`FlowIdentifier`. Any future seed script follows the same rule.")

    doc.h3("G.  Organization-Wide Email Address")
    doc.p(
        "Required for showroom passcodes. Without one, Apex sends as the running user - on the "
        "showroom that is the site guest, whose address is a `.org.force.com` domain that no real "
        "mail provider will authenticate. Salesforce reports success, the send counts against the "
        "daily cap, and nothing arrives.")
    doc.bullets([
        "Setup, Email, Organization-Wide Addresses, Add.",
        "Use a real, monitored address.",
        "Verify it. An **unverified** address fails the whole call, so it is worse than none.",
        "Tick **Allow All Profiles**. That checkbox is what makes it usable by the guest user.",
    ], numbered=True)

    doc.h3("H.  The Virtual Showroom site")
    doc.bullets([
        "Setup, Digital Experiences, Settings: enable Digital Experiences if it is not already.",
        "All Sites, New: the LWR **Build Your Own** template, with the public path `showroom`.",
        "In Experience Builder, drag the **Virtual Showroom** component onto the Home page.",
        "Settings, General: tick **Public Access** (\"Guest users can see and interact with the "
        "site without logging in\").",
        "From the Guest User Profile section, open the guest user (\"Virtual Showroom Site Guest "
        "User\") and assign the permission set labelled **Virtual Showroom Guest** (API name "
        "`Showroom_Guest`; the label is what the picker shows).",
        "**Publish.** The publish dialog shows the site address, `https://<x>.my.site.com/showroom`; "
        "its domain is the value for step E.",
    ], numbered=True)
    doc.callout(
        "trap",
        "Deploying a component does not update a published site",
        "LWR bundles component JavaScript at publish time. Apex changes take effect immediately, "
        "which makes this worse: server-side fixes appear instantly while a component fix appears "
        "to do nothing. **The tell is byte-identical output after a deploy - that means your code "
        "is not running, not that the fix is wrong.** Republish after every component change, and "
        "confirm a changed bundle hash before writing a second fix.")
    doc.callout(
        "tip",
        "Static resources are served from a different path on an Experience site",
        "Experience Cloud serves them from `<sitePrefix>/sfsites/c/resource/<name>` and answers the "
        "bare path with **503**, not 404 - a status that reads like a permission problem and is "
        "purely a wrong path. The viewer tries an ordered list of candidate paths, so a few 404s in "
        "a guest console before each model appears are expected. A placeholder box means a "
        "genuinely missing asset.")

    doc.h3("I.  The quote document")
    doc.p("Two engines are available. The modern one is preferred.")
    doc.table(
        ["Engine", "Button", "Template lives as", "Notes"],
        [
            ["**Document Builder**", "**Generate Quote Document** (standard)",
             "A `FlexiPage` named `Mosaic_Quote`, created in the org by the setup page",
             "Preferred. Custom sections are Lightning web components with a "
             "`lightning__ServiceDocument` target. Needs the `DocumentBuilderUser` permission set - "
             "the doc-gen ones are not enough."],
            ["Classic Quote Template", "Create PDF", "Not in the Metadata API at all",
             "Fallback. Cannot be retrieved, diffed or deployed; it has to be rebuilt by hand in "
             "every org. Renders the drawing from a rich text field."],
        ],
        widths=[1.35, 1.35, 1.6, 2.39],
        caption="Quote document engines.",
    )
    doc.p(
        "The template is not shipped as a FlexiPage. Document Builder's server-side generator "
        "cannot render a template that lives inside a package: Create PDF leaves the "
        "`QuoteDocument` at status Generating with no file, indefinitely, while the identical "
        "template created locally completes in seconds. The package therefore carries the template "
        "as a definition, the `quoteDocumentTemplate` static resource, and setup page step 12 "
        "creates it in the org through the Tooling API as a template of the org's own, "
        "**Mosaic Quote**, with the component names qualified for whichever package flavour is "
        "installed.")
    doc.bullets([
        "Assign the **`DocumentBuilderUser`** permission set (setup page step 11 has a button "
        "for this). Document Builder itself must be enabled: Setup, Feature Settings, Revenue "
        "Cloud, Document Builder.",
        "Press **Create template** on step 12. It needs the callout credentials from step 3. "
        "Pressing it again when the template exists is harmless.",
        "Open **Setup, Feature Settings, Revenue Cloud, Document Builder, Mosaic Quote**, press "
        "**Activate** and choose **Assign as Org Default**. Document Builder supports one active "
        "template, and the standard **Generate Quote Document** button always uses the org "
        "default; there is no template picker.",
        "Content belongs in the template's `main` region. A full-width section dropped into the "
        "`footer` region renders an error banner instead of the document.",
        "**Generate Quote Document** (Document Builder) and the standard **Create PDF** (classic "
        "Quote Template) are different buttons on different engines. Pressing Create PDF does not "
        "reach a Document Builder template, and deactivating classic templates does not redirect "
        "it.",
    ])

    doc.h3("J.  Page layouts and actions")
    doc.bullets([
        "Add the **Create Showroom Link** quick action (`Quote.Create_Showroom_Link`) to the "
        "Quote page layout, in the Salesforce Mobile and Lightning Experience Actions section.",
        "Add the **Files** related list to the Quote page layout, so snapshots and signatures are "
        "visible.",
        "Add `Configured_SKU__c`, `Configuration_Payload__c` and `Configuration_Snapshot_Id__c` "
        "to both the Quote Line Item and Order Product layouts, in a **3D Configuration** "
        "section. Those two layouts are not packaged (see 3.2), and a packaged field is not on "
        "any layout by default - a separate thing from the FLS trap.",
        "If the classic Quote Template is in use rather than Document Builder, add "
        "`Saved_Configuration__c` to it in a one-column section.",
    ])

    doc.h3("K.  Verify the installation")
    doc.bullets([
        "The setup page shows every step done or marked complete.",
        "Add the demo Medical Cart to a quote, press Configure, and confirm the 3D panel renders.",
        "Select a component from a hotspot dot and confirm the standard panel follows.",
        "Save Snapshot, then Save and Exit. Check the three fields on the quote line.",
        "Press **Generate Quote Document** on the quote, confirm the drawing appears in the "
        "preview, then press Create PDF and confirm the file lands under the quote's Files.",
        "Create a showroom link, open it with no session, and complete a signature.",
    ])

    # ---------------------------------------------------------------- 3.4
    doc.h2("3.4  Routine operations")
    doc.h3("Commands")
    doc.code("""
sf project deploy start -o <ORG>                                  # deploy everything
sf project deploy start -o <ORG> --source-dir <path>              # deploy one folder
sf apex run test -o <ORG> --code-coverage --result-format human   # Apex tests
sf apex run -o <ORG> --file data/demo/<family>/01-attributes.apex # a setup script
sf org open -o <ORG>

sf package version create --package Mosaic --target-dev-hub <HUB> --installation-key-bypass \\
   --definition-file config/project-scratch-def-shape.json --code-coverage --wait 30
sf package version list --packages Mosaic --target-dev-hub <HUB>
sf package update --package Mosaic --target-dev-hub <HUB> --description "..."   # install-page text

npm run test:unit          # Jest
npm run lint
npm run prettier           # 180-character lines; the pre-commit hook enforces it

node scripts/tools/inspect-glb.mjs <file.glb>       # node names and scene-space bounds
node scripts/tools/generate-box-glb.mjs <out.glb> <w> <h> <d> <hex>   # placeholder geometry
node scripts/tools/build-seed-resource.mjs          # regenerate demoSeedScripts from data/demo
node scripts/tools/make-app-logo.mjs                # regenerate the Mosaic logo content asset
python docs/guide-source/diagrams.py docs/guide-source/figures
python docs/guide-source/build_doc.py       # regenerate this handbook
""")

    doc.h3("Demo day checklist")
    doc.table(
        ["", "Item"],
        [
            ["[  ]", "**Do not deploy product metadata on the day.** The first configure after any "
                     "product metadata change costs around twelve seconds instead of just over one, "
                     "because Revenue Cloud rebuilds its caches. That cost lands on the opening "
                     "screen."],
            ["[  ]", "**Warm the org**: open and close one full Configure session beforehand."],
            ["[  ]", "**Republish the Experience site** if any component changed since the last "
                     "publish."],
            ["[  ]", "**Press Save Snapshot** on any quote whose document you intend to show. "
                     "Capture is manual by design, so an unsnapshotted quote prints with no "
                     "drawing."],
            ["[  ]", "Clear `Showroom_Token__c` records left over from testing. Every one is a "
                     "live, working URL into a real quote."],
            ["[  ]", "Check that no retired or legacy products are visible in Add Products."],
            ["[  ]", "Have the offline `MockBridge` path ready as a stage fallback."],
        ],
        widths=[0.45, 6.24], font_size=9,
        caption="Before a live demo.",
    )

    doc.h3("Clearing test share links")
    doc.code("""
delete [SELECT Id FROM Showroom_Token__c];
""")
    doc.p(
        "Run as anonymous Apex. A CSV written by PowerShell's `Set-Content -Encoding utf8` is "
        "rejected by `sf data delete bulk` because of the byte order mark, with the misleading "
        "message \"The 'delete' batch must contain only ids\".")

    # ---------------------------------------------------------------- 3.5
    doc.h2("3.5  Troubleshooting index")
    doc.p("Symptoms that are not specific to a newly added product.")
    doc.table(
        ["Symptom", "Cause", "Fix"],
        [
            ["Mosaic Setup \"page doesn't exist\" after install",
             "The tab is hidden on every profile, and lives only in the Mosaic app; both grants "
             "are in `Configurator_User`.",
             "Assign `Configurator_User` from Setup, then open App Launcher, Mosaic."],
            ["Every model 404s in a managed install",
             "`StaticResource.Name` is namespace-qualified while the metadata stores the plain "
             "name, so the resolved URL is wrong - not merely uncached.",
             "Already handled by `resolveAssetUrl`, which strips the prefix to match and emits "
             "the qualified name. If it recurs, check the emitted `assetUrl` for the prefix."],
            ["\"The named credential Self_Org_API might not exist\" in a managed install",
             "A bare `callout:Self_Org_API` does not find `MOSAIC_3D__Self_Org_API`.",
             "Every callout must go through `ConfiguratorApiService.calloutCredentialName()`."],
            ["Register flow fails, shown as `[object Object]`",
             "The `FlowIdentifier` was namespace-qualified. Revenue Cloud validates the plain "
             "name. (A DML error reaches the component as `pageErrors`, not `message`.)",
             "Use `X3D_Configurator_Product_Config` unqualified, in every package form."],
            ["Cannot save the packaged Named Credential's URL",
             "A managed Named Credential defaults to developer control and is locked in the "
             "subscriber org.",
             "The credential in source declares `ManagedByNamespace` = `SubscriberMode`. Confirm "
             "the installed version carries it; the Setup page's own two access fields do not "
             "unlock it."],
            ["Managed install fails: \"Definition for component c:product3dViewer can not be "
             "found\"",
             "The version was built with `--skip-validation`, so `c:` references were never "
             "rewritten to the namespace.",
             "Build with validation. Its separate quota does not help the managed package."],
            ["Upgrade refused: \"You cannot upgrade a beta package\"",
             "Managed beta versions are not upgradeable.",
             "Uninstall and install, or promote a version to Released, which locks it."],
            ["Load Demo Product Data fails to compile a script",
             "The Tooling API endpoint must be `v67.0`; at the package's own `v64.0` some Revenue "
             "Cloud fields are not visible to compilation.",
             "Already pinned in `DemoProductSeeder`. If it recurs on a new field, check the "
             "version first."],
            ["Every Business API call returns 403 `FUNCTIONALITY_NOT_ENABLED`",
             "The 'Product Configurator API User' permission is not granted. Not an Edition or "
             "licensing problem, and it does not appear in permission set assignment queries.",
             "Tick it in a permission set's User Permissions tab."],
            ["`INVALID_SESSION_ID` from Apex, but the same call works from the command line",
             "The callout is using a Lightning session. These endpoints reject it.",
             "Route through the Named Credential. Never use `UserInfo.getSessionId()`."],
            ["A component fix appears to do nothing on the guest site",
             "LWR is still serving the bundle built at the last publish.",
             "Republish. Confirm a changed bundle hash before writing a second fix."],
            ["A redeployed model does not appear anywhere",
             "The static resource URL is stable and cached beyond the browser, or the bytes never "
             "deployed.",
             "Compare `StaticResource.BodyLength` against the local file size. The emitted URL "
             "carries a version stamp, so if the bytes changed the URL changes."],
            ["A guest action fails with a generic error and no exception is caught",
             "Something called a session or identity API. The platform terminates the whole request "
             "for a guest user, and `try/catch` does not save you.",
             "Never call a session or identity API in guest-reachable code. Diagnose with a trace "
             "flag on the guest user; the message is on `ApexLog.Status`."],
            ["A guest-created file is invisible on the record",
             "A guest can create a `ContentVersion` but cannot create the "
             "`ContentDocumentLink` that attaches it.",
             "Store the file's data on the token and attach it later from the rep's context. Never "
             "swallow the failure - two swallowed failures in a row is what hid this."],
            ["Passcode email reports success and never arrives",
             "No Organization-Wide Email Address, so the sender is the guest user's "
             "`.org.force.com` address.",
             "Create and verify one, with Allow All Profiles ticked."],
            ["Clicking a hotspot does nothing and the panel says so",
             "The rep has drilled into a component. The viewer refuses to publish while the "
             "configurator is scoped elsewhere, because the selection would name references the "
             "Data Manager cannot resolve.",
             "Finish or leave the drill-down. This is correct behaviour, not a fault."],
            ["The configurator hangs on 'Processing' with every field disabled",
             "A selection message was published with a missing, invented or stale key.",
             "Cancel and reopen. Never invent a message payload - capture the real one from the "
             "standard panel and mirror it exactly."],
            ["Selecting works but deselecting fails intermittently",
             "The quote line id for a just-added component is minted by Revenue Cloud and not "
             "published immediately.",
             "Already handled by a bounded retry. If it recurs, investigate the id being published, "
             "not click concurrency."],
            ["An attribute change takes two to three seconds",
             "That is the platform's own round trip, of which roughly 1.5 seconds is the pricing "
             "pass. The viewer makes no callout at all on an attribute change.",
             "Nothing to fix in this code. The Instant Pricing toggle in the configurator header is "
             "the native lever."],
            ["Pages of blank space in the generated quote document",
             "A `page-break-inside: avoid` rule on a block taller than a page. The engine cannot fit "
             "it, so it moves the whole block and leaves the gap.",
             "Make the smallest correct thing atomic - a heading with its image, a single table row "
             "- never a whole section. Also avoid `overflow: hidden` on a document section "
             "container."],
            ["A signed quote reports drift that did not happen",
             "The fingerprint captured something that changes on every read.",
             "The fingerprint must cover only what the customer was shown. Any change to the "
             "payload's shape must re-stamp already-signed tokens in the same change."],
            ["A deploy failed but some components reported OK",
             "A failed deploy rolls back **every** component in it, whatever the per-component "
             "lines say.",
             "Treat nothing in a failed deploy as deployed. Re-deploy the whole set once each piece "
             "is valid."],
            ["A field rename produced two fields",
             "A metadata deploy cannot rename in place; a changed API name creates a second field.",
             "Create new, repoint every reference, deploy as one change, then delete the old one. "
             "**Deleting a field silently drops it from every page layout and document template.**"],
        ],
        widths=[1.7, 2.5, 2.49],
        caption="Operational troubleshooting.",
    )

    # ---------------------------------------------------------------- 3.6
    doc.h2("3.6  Limits and quotas to design around")
    doc.table(
        ["Limit", "Value", "Consequence"],
        [
            ["Package version creates, Developer Edition Dev Hub", "6 per rolling 24 hours",
             "A day of iterating with a tester uses them all. Check `sf limits api display` "
             "before promising a rebuild; a second Dev Hub is a second counter."],
            ["Package validation build", "About 6 minutes for the scratch org plus the build",
             "Budget ten minutes per attempt, and read the top-level status - a failed test rolls "
             "back every component the log reported as successful."],
            ["Configuration nesting depth", "About five levels", "Check before designing anything "
                                                                 "recursive."],
            ["Configurator session lifetime", "Up to 45 minutes, shorter in practice",
             "An idle rep sees 'Your context has expired'. Cancel and reopen."],
            ["Static resource size", "5 MB per resource", "Keep models under 2 MB."],
            ["`StaticResource.Description`", "255 characters", "A longer one fails the deploy."],
            ["Custom metadata label and API name", "40 characters each",
             "Either overrun rolls back the whole deploy."],
            ["`PermissionSet.description`", "255 characters", "Same."],
            ["Decision table refresh", "20 per hour, minutes each", "Plan product work in batches."],
            ["Apex single emails, Developer Edition", "15 per day org-wide",
             "Fifteen passcode requests a day, shared with everything else. Worth stating to a "
             "prospect."],
            ["Configure round trip", "2.3 to 3.0 seconds with pricing and rules",
             "About 1.5 seconds of that is pricing. Run-to-run variance is around 30 percent, which "
             "is why it feels intermittent."],
            ["First configure after a product metadata change", "About 12 seconds",
             "Once, then warm. Never let it land on a demo's opening screen."],
        ],
        widths=[1.9, 1.5, 3.29],
        caption="Platform limits.",
    )

    doc.h2("3.7  Things that are deliberate and should not be 'fixed'")
    doc.table(
        ["Behaviour", "Why it is that way"],
        [
            ["The setup page distinguishes 'done' from 'marked complete'",
             "Auto-verified (green) and an administrator's own say-so (purple) must never look the "
             "same; a checklist that ticks something off wrongly is worse than one that admits it "
             "cannot tell. The credential step is proven by a test callout, never self-attested."],
            ["The setup page is one ordered list, not tabs",
             "An Automatic/Manual split was tried and forced a 'do 1-4 here, then the other tab, "
             "then 5-6' dance. Dependency order in a single list needs no such instruction."],
            ["The demo product is a real product, de-branded",
             "`Medical_Cart` replaced two neutral sample families because a richer product "
             "exercises attributes, model swaps, mutual exclusion and a 21-part layout. Its brand "
             "was removed from every record, resource and org row before it entered the package."],
            ["Snapshot capture is a button, not automatic",
             "The image lands on customer-facing paperwork, so the rep chooses both the moment and "
             "the camera angle. Automatic capture took whatever angle the model happened to be at, "
             "which with auto-rotate running is arbitrary. The capture is deliberately what you "
             "see: it imposes no angle of its own."],
            ["The camera frames the model once and never again",
             "Re-framing on every change moved the camera at the exact moment the thing the user "
             "was looking for appeared. The camera presets are the deliberate way back."],
            ["Hotspot dots start hidden",
             "The first thing anyone should see is the product. On a real product line the dots "
             "outnumber it, and a customer in the showroom has no idea what a dot means."],
            ["Hotspot dots behave like stickers",
             "A dot sits where its part meets the body and is drawn only when that face is in view: "
             "hidden behind the model, or on a face turned away or edge-on, it disappears. A dot "
             "you can see is therefore always one you can click, and the part lands where the dot "
             "was. A mounting point enclosed inside the body, such as a drawer insert, stays "
             "visible from every angle. Nothing is authored for this; it is derived from the "
             "geometry, so every product gets it."],
            ["A share link is reused, not reminted",
             "A rep who presses the button twice must not silently invalidate a URL already sent. "
             "Reminting is a separate, named action. Reuse only ever matches a link with the **same "
             "protection settings** - a convenience must never discard a security decision."],
            ["Deleting a link requires revoking it first",
             "Deleting a live link is an invisible revocation: the URL stops working with no record "
             "that it existed or who withdrew it. A signed link is never deletable at all."],
            ["Expiry has no scheduled job",
             "Expiry is checked on every request and derived at read time by a formula field, so a "
             "link dies on its date whether or not any job ran. Before adding a scheduled job, "
             "check whether the value can simply be derived."],
            ["The showroom uses RCA's native panels wherever it can",
             "If Revenue Cloud already does something natively, use its version even when a custom "
             "one would be one click shorter. The custom surface is the 3D canvas and its hotspots; "
             "everything else is native."],
            ["Totals print every row including zeros",
             "A blank label looks broken; a printed zero is a statement."],
        ],
        widths=[1.9, 4.79],
        caption="Deliberate decisions.",
    )


# ------------------------------------------------------------------------------ Appendices
def appendices(doc):
    doc.h1("Appendix A  ·  Configurator_Asset__mdt field reference")
    doc.p(
        "Every field, what it is for, and which row kind uses it. The same text is available as "
        "inline help on the field itself, so an author does not need this document open.")

    fields = [
        ("Product_Family__c", "Product Family", "Text 80", "Both",
         "Groups every record belonging to one product. All the parts and style rules for a product "
         "share this value, and it is what the viewer queries on. Invent one per product; it is "
         "never shown to a customer."),
        ("Record_Type__c", "Record Type", "Picklist", "Both",
         "`Part` or `Style Rule`. An explicit discriminator on purpose: rows used to be told apart "
         "by which fields happened to be populated, which nobody could read at a glance."),
        ("Sequence__c", "Sequence", "Number", "Both",
         "Display order. Parts are shown in this order within their group; style rules are "
         "evaluated in this order. Leave gaps so a row can be slotted in later."),
        ("Is_Frame__c", "Is Base Product", "Checkbox", "Part",
         "Ticked on the one row that is the product itself rather than an add-on. Exactly one per "
         "family. The base product carries the family's mode, and its option code is the join back "
         "to the Salesforce product."),
        ("Option_Code__c", "Option Code", "Text 80", "Part",
         "The `ProductCode` of this piece. On the base product row this **must** equal the bundle's "
         "own `ProductCode`; that match is how the flow finds this metadata from the product being "
         "configured."),
        ("Step_Key__c", "Component Group", "Text 80", "Part",
         "The `ProductComponentGroup` this add-on belongs to. Parts sharing a value are grouped "
         "together in the viewer, matching the option groups Revenue Cloud shows. Blank on the base "
         "product row."),
        ("Mode__c", "Placement Mode", "Picklist", "Base product only",
         "`slot` means parts stack into numbered bays, sized by Slot Size. `attach` means parts sit "
         "at the coordinates in Position. A property of the whole family, read only from the base "
         "product row."),
        ("Slot_Size__c", "Slot Size", "Number", "Part, slot mode",
         "On the base product, the total number of bays. On an add-on, how many bays it consumes."),
        ("Model_Asset_URL__c", "3D Model", "Text 255", "Both",
         "The GLB to render. A static resource name resolves to a versioned resource URL; a value "
         "starting with `/` or `http` is used unchanged. On a part this is its normal model; on a "
         "style rule it **replaces** the target's model while that value is selected."),
        ("Position__c", "Position (x,y,z)", "Text 100", "Both",
         "Where this sits, in metres, as three numbers. On a part it is the normal position; on a "
         "style rule it moves the target while that value is selected. Use the Arrange tool rather "
         "than typing coordinates."),
        ("Rotation__c", "Rotation (x,y,z)", "Text 100", "Both",
         "Rotation in degrees, same order as Position. Same rule: on a part it is the normal "
         "rotation, on a style rule it turns the target."),
        ("Attribute_Code__c", "When Attribute", "Text 80", "Style Rule",
         "The `Code` of the `AttributeDefinition` that triggers this rule. Stored as the portable "
         "code, never the org-specific id, so the same records deploy to any org."),
        ("Attribute_Value__c", "Is Set To", "Text 255", "Style Rule",
         "The value that switches this rule on, written exactly as it appears in the picklist. The "
         "matching picklist value id is resolved at runtime, because that is what Revenue Cloud "
         "publishes when the value changes."),
        ("Target__c", "Applies To", "Text 80", "Style Rule",
         "Which part this rule changes: `frame` for the base product, an option code for one part, "
         "or a component group name for a whole group. Resolved most-specific-first."),
        ("Target_Node__c", "Target Node", "Text 255", "Style Rule",
         "Limits a colour change to named meshes inside the target. `|` alternates and `*` "
         "wildcards; matching is anchored and case-insensitive. Blank repaints the whole target. "
         "Get mesh names from `inspect-glb.mjs`."),
        ("Color_Hex__c", "Colour", "Text 20", "Style Rule",
         "Repaints the target while this value is selected. Colour and model are independent: a "
         "rule can do either, both, or neither."),
        ("Sku_Template__c", "SKU Template", "Text 255", "Base product only",
         "Composes the part number from attribute values, e.g. `ACME{SIZE}-{COLOUR}`. Each "
         "placeholder names an `AttributeDefinition.Code`. An unresolved placeholder becomes `?`. "
         "Blank uses the default root-plus-components code."),
        ("Usdz_Asset_URL__c", "USDZ Model (AR)", "Text 255", "Part",
         "Optional USDZ for iOS AR Quick Look. Android uses the GLB directly."),
    ]
    doc.table(
        ["Field", "Label", "Type", "Used by", "Meaning"],
        [[f"`{a}`", b, c, d, e] for a, b, c, d, e in fields],
        widths=[1.32, 0.92, 0.72, 0.83, 2.90],
        font_size=8,
        caption="Configurator_Asset__mdt, all 18 fields.",
    )

    doc.h1("Appendix B  ·  The viewer config contract")
    doc.p(
        "`ProductConfigProvider` assembles this JSON from the metadata and hands it to the viewer. "
        "It is the viewer's only source of product and placement truth; Revenue Cloud's own response "
        "is the only source of selection truth. The formal schema is "
        "`docs/viewer-config.schema.json`, and it sets `additionalProperties: false`, so a new key "
        "needs a schema entry or the config fails its own validation.")
    doc.code("""
{
  "productFamily": "Acme_Unit",
  "productName":   "Acme Configurable Unit",
  "mode":          "attach",
  "frame": {
    "optionCode": "ACME-BASE",
    "label":      "Acme Configurable Unit",
    "assetUrl":   "/resource/1725000000000/acmeBase",
    "metadataRecordName": "Acme_Base"
  },
  "steps": [
    {
      "key": "Accessories",
      "options": [
        {
          "optionCode": "ACME-ACC-A",
          "label":      "Accessory A",
          "assetUrl":   "/resource/1725000000000/acmeAccA",
          "position":   { "x": 0.34, "y": 0.39, "z": -0.28 },
          "rotation":   { "x": 0, "y": 180, "z": 0 },
          "metadataRecordName": "Acme_Acc_A"
        }
      ]
    }
  ],
  "attributes": {
    "<AttributeDefinition Id>": {
      "code": "ACME_FINISH",
      "valueStyles": {
        "Graphite":            { "colorHex": "#3A3A3C", "target": "frame" },
        "<AttributePicklistValue Id>": { "colorHex": "#3A3A3C", "target": "frame" }
      }
    }
  }
}
""")
    doc.bullets([
        "**Every style is registered twice**: once under the authored text and once under the "
        "resolved picklist value id. Revenue Cloud publishes the id when a picklist value changes, "
        "while metadata authors naturally write the label. Registering both is what stops attribute "
        "styling failing silently.",
        "An unknown product returns a valid but empty config - `productFamily: null`, `frame: "
        "null` - and the viewer names the product and says to author a base product record, rather "
        "than throwing.",
        "The config carries `AttributeDefinition` and `AttributePicklistValue` ids. These are "
        "product metadata carrying no customer data, and they are the one documented exception to "
        "the rule that no record ids reach a guest surface. Removing them would break "
        "attribute-driven rendering in the showroom.",
    ])

    doc.h1("Appendix C  ·  Tooling reference")
    doc.table(
        ["Tool", "What it does"],
        [
            ["`scripts/tools/inspect-glb.mjs`",
             "Reports a model's node names and its bounding box **in scene space**. Scene space is "
             "the point: local accessor bounds ignore every node transform between the mesh and the "
             "root, which silently produces positions that put a part in mid-air."],
            ["`scripts/tools/generate-box-glb.mjs`",
             "Generates a valid box `.glb` at a given size and colour. The placeholder-geometry "
             "authoring path; no art pipeline needed."],
            ["`scripts/tools/glb-builder.mjs`",
             "A small library for generating models from primitives: boxes, cylinders, extruded "
             "profiles, rounded rectangles. Used where models are computed rather than supplied."],
            ["`scripts/tools/normalize-glb.mjs`", "Normalises a supplied model's transform "
                                                  "conventions."],
            ["`scripts/tools/recolor-glb.mjs`",
             "Rewrites vertex colours for meshes matching a name pattern, and can drop a mesh "
             "entirely. **Appends a private colour buffer per recoloured primitive** rather than "
             "editing in place, because supplied files routinely share one buffer across many "
             "meshes and an in-place edit aliases across all of them."],
            ["`scripts/tools/sim-placement.mjs`", "Simulates the viewer's placement arithmetic "
                                                  "outside the browser."],
            ["`scripts/tools/verify-*-placement.mjs`",
             "Applies the viewer's exact placement maths to the real model bounds and fails on any "
             "interpenetrating pair. Reads the **deployed** metadata, so it cannot drift from what "
             "the org renders. Copy one of these per product family."],
            ["`scripts/tools/docx-builder.mjs`", "A dependency-free `.docx` writer used by other "
                                                 "generated documents in this repository."],
            ["`docs/guide-source/`", "Generates this handbook: `diagrams.py` draws the "
                                             "figures, `build_doc.py` assembles the document. "
                                             "Requires `python-docx` and `pillow`."],
        ],
        widths=[1.85, 4.84],
        caption="Repository tooling.",
    )

    doc.h1("Appendix D  ·  Glossary")
    doc.table(
        ["Term", "Meaning"],
        [
            ["Attach mode", "Placement paradigm where parts sit at authored coordinates. The usual "
                            "choice."],
            ["Slot mode", "Placement paradigm where parts stack into numbered bays and consume a "
                          "number of them. For rack-like products."],
            ["Base product", "The row with Is Base Product ticked: the product itself, as opposed "
                             "to anything added to it. One per family."],
            ["Bridge", "`configuratorBridge`, the only module that talks to Revenue Cloud's APIs."],
            ["Component", "A separately priced product added to a bundle, reaching the quote as its "
                          "own line."],
            ["Attribute", "A value stored on an existing quote line describing the product it "
                          "belongs to."],
            ["Data Manager", "The standard configurator component that holds the in-session "
                             "transaction state until Save and Exit."],
            ["Drill-down", "Configuring a component from inside the bundle's configuration. The "
                           "configurator's scope moves to the child product."],
            ["Fingerprint", "A hash of exactly what a customer was shown, stamped at signing and "
                            "recomputed on later reads to detect drift."],
            ["Hotspot dot", "A marker at the point where a component meets the body, shown only "
                            "while that face is in view, that selects or clears the component."],
            ["Medical_Cart", "The product family shipped in the package as the demo product: a "
                             "configurable clinical cart with 21 accessories, six styled "
                             "attributes and fourteen drawer layouts. Its org data is loaded from "
                             "the setup page."],
            ["MockBridge", "The offline bridge implementation. A first-class deliverable: it lets "
                           "the viewer be demoed with no org and no network."],
            ["Mosaic", "The product name, and the name of both packages. A mosaic is a whole "
                       "picture assembled from separate pieces, which is what a configurator does "
                       "with options. Tagline: 'Build it part by part, in 3D.'"],
            ["Mosaic Setup", "The tab in the Mosaic app holding the post-install checklist. "
                             "`/lightning/n/Configurator_Setup`."],
            ["Namespace", "`MOSAIC_3D`, applied by the managed package to every component's API "
                          "name. The unlocked package has none. See 3.1 for what the code has to "
                          "resolve as a result."],
            ["Product family", "The invented grouping key shared by every metadata record for one "
                               "product."],
            ["Style rule", "A metadata row saying what an attribute value changes: colour, model, "
                           "or position."],
            ["Viewer config", "The JSON contract between the metadata and the viewer. See "
                              "Appendix B."],
        ],
        widths=[1.35, 5.34],
        caption="Glossary.",
    )

    doc.h1("Appendix E  ·  Where things live")
    doc.p(
        "`force-app/` is the package. Everything else in the repository is tooling, reference or "
        "product data that is deliberately excluded from it. The managed-package folder, "
        "`IPT_Revenue_Project_Managed`, is a sibling holding a copy of `force-app` and `config` "
        "with the namespace set.")
    doc.code("""
force-app/main/default/          THE PACKAGE (unlocked here; managed copy in the sibling folder)
  lwc/
    product3dViewer/          the viewer, product-agnostic, config-JSON driven
    configuratorBridge/       the only Revenue Cloud-coupled code
    showroom/                 the guest page
    showroomLinkAction/       the rep-facing Create Showroom Link panel
    signaturePad/             draw / upload / paste a signature
    quoteConfigurationSection/  quote document: drawing and options
    quoteLineTable/             quote document: lines and totals
    quoteSignatureBlock/        quote document: signature
    quoteDocumentFormat/        shared formatting for the document sections
    configuratorSetupGuide/     the Mosaic Setup page
  classes/                    Apex services, one <Noun>Service per concern, plus
                              ConfiguratorSetupService and DemoProductSeeder for the setup page
  objects/
    Configurator_Asset__mdt/  the metadata model; layouts and help text are its documentation
    Showroom_Token__c/        one record per share link
    Configurator_Admin__c/    hierarchy custom setting
    Quote/                    Saved_Configuration__c
    QuoteLineItem/, OrderItem/  the three configuration fields (fields only, no layouts)
  customMetadata/             the authored Part and Style Rule records (Medical_Cart)
  staticresources/            three.js bundle, one resource per model, demoSeedScripts, quoteDocumentTemplate
  flows/                      X3D_Configurator_Product_Config, the packaged configurator flow
  flexipages/                 Configurator_Setup (the setup page)
  applications/               Configurator_3D - the "Mosaic" app, with the logo
  tabs/                       Configurator_Setup - "Mosaic Setup"
  contentassets/              Mosaic_Logo
  permissionsets/             Configurator_User, Showroom_Guest
  quickActions/               Quote.Create_Showroom_Link
  namedCredentials/           Self_Org_API, URL placeholdered; ManagedByNamespace = SubscriberMode
  externalCredentials/        Self_Org_API, token endpoint placeholdered
  layouts/                    Mosaic's own objects only; never the standard objects
  triggers/                   OrderItemConfiguration

product-data/                 product families excluded from the package (records + models)
reference/                    retrieved org settings and the local External Client App, not packaged
data/demo/<family>/           product setup scripts; records, not deployable metadata
docs/                         this handbook, the viewer config schema, API contracts, spikes
scripts/tools/                model inspection, generation, verification, document generation,
                              build-seed-resource.mjs, make-app-logo.mjs
lib/threejs-r128/             the three.js source bundled into the static resource
config/                       scratch org definitions; -shape.json drives the package build
""")
    doc.callout(
        "tip",
        "The field help text is the model's documentation",
        "Every field on `Configurator_Asset__mdt` carries both a description and inline help text, "
        "and the page layout groups fields by the role they play. An author working in Setup should "
        "not need this document open. If something here becomes untrue, fix the help text as well.")


def main():
    doc = Doc()
    doc.footer_page_numbers("Mosaic  ·  3D Product Configurator for Salesforce Revenue Cloud")
    cover(doc)
    table_of_contents(doc)
    part_architecture(doc)
    part_onboarding(doc)
    part_runbook(doc)
    appendices(doc)
    out = sys.argv[1] if len(sys.argv) > 1 else OUT
    doc.save(out)
    finalize(out)


def finalize(path):
    """Fills the table of contents through Word so the file opens without an "update fields?" prompt; falls back to update-on-open without Word."""
    import subprocess

    script = os.path.join(HERE, "finalize-docx.ps1")
    result = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script, path], capture_output=True, text=True)
    if result.returncode == 0:
        print(result.stdout.strip())
        return
    print("Word not available; the table of contents will be filled when the file is first opened")
    d = Document(path)
    el = OxmlElement("w:updateFields")
    el.set(qn("w:val"), "true")
    d.settings.element.append(el)
    d.save(path)


if __name__ == "__main__":
    main()
