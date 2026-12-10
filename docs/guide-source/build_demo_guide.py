#!/usr/bin/env python3
"""
Builds docs/Mosaic-Demo-Guide.docx - how to run the Mosaic demo, what to say at each step, the feature
inventory, and what to do when something goes wrong. Screenshots come from docs/demo-guide/screenshots.

    pip install python-docx pillow
    python docs/guide-source/build_demo_guide.py

Reuses the Doc helper and house style from build_doc.py: plain hyphens, never em dashes.
"""

import os
import sys

from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.shared import Inches, Pt

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_doc import BLUE, BODY_WIDTH, DARKBLUE, MUTED, Doc, fixed_layout, keep_with_next, table_borders  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
SHOTS = os.path.join(REPO, "docs", "demo-guide", "screenshots")
OUT = os.path.join(REPO, "docs", "Mosaic-Demo-Guide.docx")

VERSION = "1.3.0.2"
DATE = "10 December 2026"


class Guide(Doc):
    def shot(self, filename, caption, width=BODY_WIDTH):
        self.figure_number += 1
        par = self.d.add_paragraph()
        par.alignment = WD_ALIGN_PARAGRAPH.CENTER
        par.paragraph_format.space_before = Pt(4)
        par.paragraph_format.space_after = Pt(2)
        par.add_run().add_picture(os.path.join(SHOTS, filename), width=Inches(width))
        cap = self.d.add_paragraph()
        cap.alignment = WD_ALIGN_PARAGRAPH.CENTER
        cap.paragraph_format.space_after = Pt(10)
        run = cap.add_run("Figure %d.  %s" % (self.figure_number, caption))
        run.font.size = Pt(8.5)
        run.font.italic = True
        run.font.color.rgb = MUTED

    def shots_side_by_side(self, left, right, caption, widths=(3.1, 3.4)):
        self.figure_number += 1
        t = self.d.add_table(rows=1, cols=2)
        t.alignment = WD_TABLE_ALIGNMENT.CENTER
        t.autofit = False
        fixed_layout(t, sum(widths) + 0.2)
        table_borders(t, None)
        for i, (name, w) in enumerate(((left, widths[0]), (right, widths[1]))):
            cell = t.cell(0, i)
            cell.width = Inches(w + 0.1)
            par = cell.paragraphs[0]
            par.alignment = WD_ALIGN_PARAGRAPH.CENTER
            par.add_run().add_picture(os.path.join(SHOTS, name), width=Inches(w))
        cap = self.d.add_paragraph()
        cap.alignment = WD_ALIGN_PARAGRAPH.CENTER
        cap.paragraph_format.space_after = Pt(10)
        run = cap.add_run("Figure %d.  %s" % (self.figure_number, caption))
        run.font.size = Pt(8.5)
        run.font.italic = True
        run.font.color.rgb = MUTED

    def step(self, number, title, do, say, watch=None):
        """One demo step: a heading, what to click, what to say, and what to point at."""
        self.h3("Step %d  ·  %s" % (number, title))
        t = self.d.add_table(rows=0, cols=2)
        t.alignment = WD_TABLE_ALIGNMENT.LEFT
        t.autofit = False
        fixed_layout(t, BODY_WIDTH)
        table_borders(t, "D6DAE0")
        rows = [("Do", do), ("Say", say)]
        if watch:
            rows.append(("Point at", watch))
        for label, text in rows:
            cells = t.add_row().cells
            cells[0].width = Inches(0.85)
            cells[1].width = Inches(BODY_WIDTH - 0.85)
            lp = cells[0].paragraphs[0]
            r = lp.add_run(label)
            r.font.bold = True
            r.font.size = Pt(9)
            r.font.color.rgb = DARKBLUE
            lp.paragraph_format.space_after = Pt(1)
            bp = cells[1].paragraphs[0]
            self._runs(bp, text)
            for run in bp.runs:
                if run.font.size is None:
                    run.font.size = Pt(9.5)
            bp.paragraph_format.space_after = Pt(1)
            bp.paragraph_format.line_spacing = 1.1
        self.d.add_paragraph().paragraph_format.space_after = Pt(2)


def cover(doc):
    d = doc.d
    for _ in range(5):
        d.add_paragraph()
    p = d.add_paragraph()
    r = p.add_run("MOSAIC  ·  BUILD IT PART BY PART, IN 3D.")
    r.font.size = Pt(11)
    r.font.bold = True
    r.font.color.rgb = BLUE
    p = d.add_paragraph()
    r = p.add_run("Demo Guide")
    r.font.size = Pt(34)
    r.font.bold = True
    r.font.color.rgb = DARKBLUE
    p = d.add_paragraph()
    r = p.add_run("How to run the demo, what to say at each step, everything the product can do, and what to do when something goes wrong.")
    r.font.size = Pt(12)
    r.font.color.rgb = MUTED
    for _ in range(2):
        d.add_paragraph()
    doc.table(
        ["", ""],
        [
            ["Product", "Mosaic - 3D product configurator for Salesforce Revenue Cloud Advanced"],
            ["Package", "Managed, namespace `MOSAIC_3D`, version %s" % VERSION],
            ["Demo org", "`MOSAIC_DEMO` (mosaic.demo@infroprotech.com) - the Sales app, quote **Medical Cart Demo Quote**"],
            ["Demo product", "Medical Cart - one bundle, 7 component groups, 4 cart-level attributes"],
            ["Running time", "12 to 15 minutes for the full story; 6 minutes for the configurator alone"],
            ["Audience of this document", "Whoever presents the demo. It is internal - it names the org, the quote and the test addresses"],
        ],
        widths=[1.7, 4.99],
        show_header=False,
        zebra=False,
        border="DADCE0",
    )
    doc.p("Document date: %s" % DATE, size=9, color=MUTED)


def part_before(doc):
    doc.h1("1  Before the demo")
    doc.p(
        "Ten minutes of preparation is the difference between a demo that flows and one that stalls on the first click. "
        "Everything below has caught us at least once.")

    doc.h2("1.1  Checklist")
    doc.table(
        ["When", "Do this", "Why"],
        [
            ["Day before", "Do not deploy any product metadata or run any setup script in `MOSAIC_DEMO`.",
             "The first Configure after a product-metadata change takes about 12 seconds while Revenue Cloud rebuilds its caches. "
             "That hit lands on the opening screen of the demo."],
            ["30 min before", "Open the demo quote, press **Configure** on the Medical Cart line, wait for the model, press **Cancel**.",
             "Warms the org. The second and every later Configure opens in about a second."],
            ["30 min before", "Open the quote's **Create Showroom Link** panel and **Revoke** any old links.",
             "The panel then opens clean, and no stale link with a stale signature confuses the story."],
            ["30 min before", "Send yourself a test passcode email and confirm it arrives.",
             "The passcode email is capped at 15 a day for the whole org. If mail is not arriving, demo an unprotected link instead."],
            ["10 min before", "Browser: close DevTools and other tabs, set zoom to **90%** on a 14-inch laptop (100% on 16-inch), full-screen the window.",
             "The 3D panel sizes itself to the window. At 90% a 14-inch screen shows the model and the whole attribute panel together."],
            ["10 min before", "In the configurator header switch **Compact Mode** on and leave **Instant Pricing** off.",
             "Compact Mode shortens the component list. Instant Pricing adds about 1.5 s of pricing to every click; press Update Prices once at the end instead."],
            ["10 min before", "Open an incognito window and have your inbox ready for the passcode.",
             "The showroom must be shown with no Salesforce login, or the point is lost."],
            ["Just before", "Have a fresh quote, or delete the Medical Cart line from the demo quote and re-add it.",
             "A quote that already carries a configured cart opens with everything selected and there is nothing left to build in front of the prospect."],
        ],
        widths=[1.0, 2.9, 2.79],
        caption="Pre-demo checklist.",
    )

    doc.h2("1.2  Adding the Medical Cart to a quote")
    doc.p(
        "The demo starts from a quote with the cart on it. If you need to add it: on the quote press **Browse Catalogs**, open "
        "**Hardware Catalog**, then **Clinical Carts**, add **Medical Cart** to the quote, and press **Configure** on its line. "
        "Only the cart is browsable - its accessories are chosen inside the configurator and never appear in the catalog on their own.")

    doc.callout(
        "tip",
        "The one-line pitch",
        "Mosaic puts a live 3D model of the product inside the standard Revenue Cloud configurator. The rep builds the product part "
        "by part and sees it take shape; Revenue Cloud still owns every rule and every price; the drawing then travels with the "
        "quote - onto the PDF, into a customer-facing showroom link, and through e-signature.")


def part_script(doc):
    doc.h1("2  The demo, step by step")
    doc.p(
        "Each step says what to click, what to say, and what to point at. The screenshots are from the real org, so the screen "
        "should look exactly like this. Steps 1 to 9 are the configurator (about 6 minutes); 10 to 14 take the build to the customer "
        "and back; 15 to 17 are optional.")

    doc.h2("2.1  Configure")
    doc.step(
        1, "Open the quote",
        "Open **Medical Cart Demo Quote** in the Sales app. Press **Configure** on the Medical Cart line (add the cart first if the quote is empty - see 1.2).",
        "\"This is a standard Revenue Cloud quote. Nothing on this page is custom. The product we are selling is a configurable "
        "medical cart with about twenty accessories, and until now the rep configured it from a list.\"",
        "The quote page and the Configure action - both standard.")
    doc.shot("01-quote-empty.png", "The demo quote before the cart is added: a standard Revenue Cloud quote page.")

    doc.step(
        2, "The configurator opens with the model",
        "Wait for the cart to appear on the right. Drag on it to rotate. Do not change anything yet.",
        "\"This is the native Revenue Cloud configurator - attributes, option groups, pricing, validation - all standard. The one "
        "thing we added is the panel on the right: the cart, in 3D, as it is currently configured. Every default you see on the left "
        "is already drawn on the right.\"",
        "Attributes and option groups on the left (standard). The 3D panel on the right. The Top / Front / Side / 3D buttons.")
    doc.shot("02-configurator-open.png", "The configurator as it opens: standard panels on the left, the 3D model on the right.")

    doc.step(
        3, "Scroll the components - the model stays put",
        "Click the **Accessories** tab and scroll the left column down.",
        "\"Seven component groups, twenty-odd parts. The model never scrolls away - it stays on screen while you work down the list, "
        "so you always see what you are building.\"",
        "The model pinned on the right while the list moves on the left.")
    doc.shot("03-components-pinned.png", "Scrolled into the Accessories group: the list moves, the model holds its place.")

    doc.step(
        4, "Add accessories",
        "Tick **Oxygen (E) Tank Holder**, **Triple Glove Box Holder**, **Extension Shelf**, **Sharps Container**, **Waste Receptacle**, "
        "**Catheter Holder** and **Cart Flashlight**. Pause between the first two so the audience sees each one land.",
        "\"Each part appears where it actually mounts on the cart - left panel, right panel, back. This is not a picture library; "
        "it is the real geometry of the real part in its real position. And every tick is a real Revenue Cloud component line "
        "with a real price.\"",
        "A part appearing the moment its box is ticked. The attribute chips in the panel header.")
    doc.shot("04-accessories-added.png", "Seven accessories ticked, each drawn on the face of the cart it mounts to.")

    doc.step(
        5, "Add a part from the model itself",
        "Gear (top right of the panel), **Show Hotspots**. Hover a blue dot to read its name, then click the one on the right panel labelled "
        "**Triple Glove Box Holder**. Click it again to remove it.",
        "\"The dots are the mounting points. Blue means available, green means it is on the cart. They behave like stickers on the surface: turn the "
        "cart and the dots on the far side disappear, so you only ever click a point you can see. Add from the model or from the list - it is the "
        "same Revenue Cloud selection either way.\"",
        "The dot going green and the holder appearing at that exact spot. The list on the left ticking itself.")
    doc.shot("24-hotspots-menu.png", "The gear menu: Rotate, Show Hotspots, Arrange.", width=4.6)
    doc.shots_side_by_side("25-hotspots-dots.png", "26-hotspot-selected.png",
                           "Hovering a dot names the part; clicking it adds the part and turns the dot green.")

    doc.step(
        6, "Change the cart colour",
        "Scroll back up. Set **Cart Colour** to **Emergency Red**, then try **Light Creme with Blue Accents** and go back to red.",
        "\"Attributes drive the look. A solid scheme paints the panels, bumper and pulls; an accent scheme paints only the bumper "
        "and pulls. The worktop stays laminate and the casters stay steel, because that is what the real product does.\"",
        "Only the painted parts change. The colour name in the header chips.")
    doc.shot("05-cart-colour.png", "Cart Colour set to Emergency Red: panels, bumper and drawer pulls repaint; worktop and casters do not.")

    doc.step(
        7, "A component with its own choices",
        "In **Tilt-Front Bins** tick **Tilt-Front Bin Unit**, then press the pencil beside it. Change **Tilt-Front Bin Count** to **6-Bin**. Press **Save** to return.",
        "\"Some parts have their own options. Revenue Cloud drills into the component - standard behaviour - and the model swaps the "
        "four-bin unit for the six-bin unit. Notice the blue notice: while you are inside one component, the 3D view tells you so.\"",
        "The notice above the model. The bin unit changing shape. The Summary panel on the left showing the component's own attribute.")
    doc.shot("06-component-attribute.png", "Drilled into the Tilt-Front Bin Unit: its own attribute changes the model.")

    doc.step(
        8, "Pick the angle",
        "Press **Front**, then **Side**, then **3D**. Drag to fine-tune. Optionally open the gear and switch **Rotate** on for a moment.",
        "\"Any angle, any time. The angle you leave it at is the one that goes on the paperwork.\"",
        "The four preset buttons.")
    doc.shot("07-front-view.png", "The Front preset: the same configuration, straight on.")

    doc.step(
        9, "Save the snapshot, then Save & Exit",
        "Press **Save Snapshot** and wait for the green toast. Press **Update Prices**, then **Save & Exit**.",
        "\"Save Snapshot captures exactly this view for the quote document - the rep decides the angle, not a machine. Save & Exit is "
        "standard; every part becomes a quote line.\"",
        "The toast: \"Snapshot saved - Create PDF on the quote will use this view.\"")
    doc.shot("08-snapshot-saved.png", "The snapshot confirmation. The button now reads Update Snapshot.", width=4.6)

    doc.h2("2.2  From build to quote")
    doc.step(
        10, "The quote lines",
        "Back on the quote, expand the Medical Cart line. Optionally open the **Quote Line Items** related list.",
        "\"One bundle line, twelve component lines, every price from Revenue Cloud's own price book. Nothing was typed. "
        "The grand total is the sum of what is on the model.\"",
        "The bundle at $8,500 with its components beneath. Grand Total $9,939.")
    doc.shot("09-quote-after-save.png", "The quote after Save & Exit: the cart and its components as real quote lines.")
    doc.shot("10-quote-line-items.png", "The Quote Line Items list: twelve lines, each priced by Revenue Cloud.")

    doc.step(
        11, "Generate the quote document",
        "Press **Generate PDF Document** (the Document Builder button; if it is hidden, open the **Show more actions** arrow). Click **Create PDF** and open the PDF.",
        "\"The document carries the drawing the rep saved, then a parts table that lists every component with its configuration - "
        "the bin size, the bin count, the divider colour - then the priced lines, then an acceptance block. All generated; nothing pasted.\"",
        "Page 1: the drawing and the Configured Build table. Page 2: the priced lines and the acceptance block.")
    doc.shots_side_by_side("11-pdf-page-1.png", "12-pdf-page-2.png",
                           "The generated quote document: the saved 3D view and the configured build, then prices and acceptance.")

    doc.h2("2.3  To the customer and back")
    doc.step(
        12, "Create a showroom link",
        "On the quote press **Create Showroom Link**. Switch **Require a one-time passcode** on and enter the address you can open on screen. Press **Get link**, then **Copy**.",
        "\"Now we send the build to the customer. No login, no licence - one link. We can protect it with a passcode sent to an address the rep "
        "chooses, and it expires on a date the admin sets.\"",
        "The passcode toggle. The expiry date under the link.")
    doc.shots_side_by_side("13-create-link.png", "14-link-created.png", "The Create Showroom Link panel before and after Get link.", widths=(3.3, 3.3))

    doc.step(
        13, "The customer opens it",
        "Paste the link into the incognito window. Press **Email me a code**, open the email, enter the code.",
        "\"The customer is not logged into anything. They see their quote number, their account, the expiry, and their cart - the same "
        "3D model, the same angle controls, every option as a chip, and the order summary with the total.\"",
        "The masked email on the passcode screen. The model and the chips. The order summary total matching the quote.")
    doc.shot("15-passcode.png", "The passcode gate. The address is masked, including the domain.", width=4.2)
    doc.shot("16-showroom-model.png", "The showroom: the customer's configured cart, with every attribute and component as a chip.", width=5.6)
    doc.shot("17-showroom-summary.png", "The order summary the customer sees - the same lines and total as the quote.", width=5.6)

    doc.step(
        14, "Accept & sign",
        "Scroll to **Accept & sign**. Enter a name and email, draw a signature (or press **Upload** / paste an image), tick the agreement, press **Accept & Sign**.",
        "\"They accept right here - draw, upload or paste a signature. The quote flips to Accepted in Salesforce and the signature is filed against it. "
        "This is our own capture; where a qualified e-signature is required, DocuSign or Adobe Sign sits behind the same button.\"",
        "The three ways to sign. The green Accepted banner that replaces the form.")
    doc.shot("18-accept-sign.png", "The acceptance form with a drawn signature.", width=4.2)
    doc.shot("22-showroom-accepted.png", "After signing: the form is replaced by the acceptance banner.", width=5.6)

    doc.step(
        15, "Back in Salesforce",
        "Return to the quote. Its status is **Accepted**. Open **Create Showroom Link** again.",
        "\"The rep sees who signed and when, with the signature itself, and every link that exists for this quote - each one can be revoked. "
        "A new link after acceptance is reference-only by default; asking the customer to sign again is a deliberate choice.\"",
        "The green Signed card. The Reference only / Request a new signature choice. The Revoke button on the link list.")
    doc.shot("19-rep-panel-signed.png", "The rep's panel after acceptance: the signature, the choice for a new link, and the link list.", width=5.4)

    doc.h2("2.4  Optional: what if the quote changes after acceptance")
    doc.step(
        16, "Change the quote, then look again",
        "Edit a quantity on any component line and save. Reopen **Create Showroom Link**, and reload the customer's link in the incognito window.",
        "\"Acceptance is tied to exactly what was accepted. Change the quote afterwards and both sides know: the rep's card turns amber, "
        "and the customer's page says the quote has changed since they signed and their signature does not cover the current version.\"",
        "The amber card in the rep's panel. The amber banner at the top of the customer's page.")
    doc.shot("20-rep-panel-changed.png", "The rep's panel once the quote has changed since it was signed.", width=5.4)
    doc.shot("21-showroom-changed.png", "The customer's page after a change: the notice sits above the model and the prices.", width=5.4)

    doc.h2("2.5  Optional: for an admin audience")
    doc.step(
        17, "The setup page",
        "App Launcher, **Mosaic**, **Mosaic Setup**.",
        "\"It installs as a managed package. This page checks the org live and walks an admin through the twelve steps - licences, "
        "permission set, credentials, site, document template - and loads the demo product with one button.\"",
        "The progress bar. The Done / Check manually badges. The Load Demo Product Data button further down.")
    doc.shot("23-setup-page.png", "The Mosaic Setup page: a live twelve-step checklist.", width=5.4)


def part_features(doc):
    doc.h1("3  What it can do")
    doc.p("The complete inventory, grouped by where it shows. Use it to answer \"can it also ...\" without guessing.")

    doc.h2("3.1  In the configurator")
    doc.table(
        ["Feature", "What it does"],
        [
            ["3D model inside the standard configurator",
             "A live model of the product being configured, in the native Revenue Cloud configurator screen. No separate app, no separate window."],
            ["Two-way sync with the standard panels",
             "Tick a component in Revenue Cloud's option groups and it appears on the model; every model change goes through Revenue Cloud, which stays the only owner of the configuration."],
            ["Components drawn where they mount",
             "Each part is a real 3D model placed at its real position - left panel, right panel, back, drawer, worktop."],
            ["Attributes change the look",
             "A colour attribute repaints exactly the parts it should. A size or count attribute swaps the part's model (bin size, bin count, shelf tiers, drawer layout)."],
            ["Component-level attributes",
             "A part with its own options (a bin's size) is edited through Revenue Cloud's standard drill-down; the model follows, and the view says which component is open."],
            ["Pinned panel",
             "The model stays on screen while the component list scrolls, and gives up canvas height on a small laptop or at high browser zoom so it always fits."],
            ["Camera presets and orbit", "Top / Front / Side / 3D buttons, drag to orbit, scroll to zoom, optional auto-rotate."],
            ["Hotspot dots", "Labelled dots at each mounting point that add or remove the part. They stick to the surface: dots on faces turned away from the camera hide, so a click always lands where it looks. Off by default; gear menu switches them on."],
            ["Save Snapshot", "Captures the current view as a PNG on the quote, superseding the previous one. The rep chooses the angle and the moment."],
            ["Rule violations", "Any configuration rule Revenue Cloud raises is shown above the model, from Revenue Cloud's own response."],
        ],
        widths=[1.9, 4.79],
    )

    doc.h2("3.2  On the quote and order")
    doc.table(
        ["Feature", "What it does"],
        [
            ["Configured SKU", "A part number composed from the configuration. Can follow a manufacturer's own pattern (a template of attribute codes)."],
            ["Configuration payload", "Every component and attribute value as JSON on the quote line, keyed by portable codes."],
            ["Snapshot file", "The saved view as a file on the quote, one per configured line, versioned rather than duplicated."],
            ["Carries to the order", "SKU, payload and snapshot copy onto the Order Product when the quote becomes an order."],
            ["Two configured products on one quote", "Each configured bundle gets its own drawing and its own section in the document and the showroom."],
        ],
        widths=[1.9, 4.79],
    )

    doc.h2("3.3  In the quote document")
    doc.table(
        ["Feature", "What it does"],
        [
            ["Document Builder template", "A Revenue Cloud Document Builder template, generated by the standard Generate PDF Document button."],
            ["Configured Build section", "The saved drawing, then a parts table listing every component and the attribute values that describe it."],
            ["Line table and totals", "Priced lines with subtotal, discount, tax, shipping and total due."],
            ["Signature block", "Prints the customer's actual captured signature once the quote is signed through the showroom."],
        ],
        widths=[1.9, 4.79],
    )

    doc.h2("3.4  Virtual Showroom")
    doc.table(
        ["Feature", "What it does"],
        [
            ["Link without login", "A public Experience Cloud page opened by an unguessable token. The customer needs no licence and no account."],
            ["Allow-listed disclosure", "The customer sees product, model, components, prices and total, their own account name and the link's state - never the rep, discounts or internal fields."],
            ["Passcode protection", "Optional 6-digit code emailed to an address the rep fixes on the link. Five guesses, then the code burns; ten sends per link."],
            ["Expiry and revocation", "Every link expires on a date; any link can be revoked from the rep's panel. A signed link stays viewable, read-only."],
            ["Accept & sign", "Name, email, drawn / uploaded / pasted signature, explicit agreement. Sets the quote to Accepted and files the signature."],
            ["Change detection", "If the quote changes after acceptance, the rep's card turns amber and the customer's page says their signature does not cover the current version."],
            ["Reuse, not remint", "Asking for a link returns the existing live one with the same protection; a new link is a deliberate act."],
        ],
        widths=[1.9, 4.79],
    )

    doc.h2("3.5  Platform")
    doc.table(
        ["Feature", "What it does"],
        [
            ["Revenue Cloud owns the rules", "No pricing, eligibility or constraint logic lives in the viewer. It renders what Revenue Cloud returns."],
            ["Products are data, not code", "A new product line is 3D models plus metadata records - which part sits where, which attribute changes what. No code, no new flow."],
            ["Managed package", "Installs from a URL as version %s; later versions upgrade in place." % VERSION],
            ["Guided setup", "A setup page that checks the org live, performs the automatable steps, and walks through the manual ones."],
            ["Demo data in one click", "Load Demo Product Data creates the Medical Cart bundle, its 22 products, attributes, groups and pricing links."],
        ],
        widths=[1.9, 4.79],
    )

    doc.h2("3.6  Not in this release")
    doc.bullets([
        "Augmented reality on the customer's phone (needs an iOS model format per part).",
        "Qualified e-signature. The capture is ours; DocuSign or Adobe Sign integrate behind the same acceptance step.",
        "Price differences between size variants of one part (Small / Medium / Large storage bin price the same) - needs attribute-based pricing configured in Revenue Cloud.",
        "A mobile layout for the showroom page.",
    ])


def part_questions(doc):
    doc.h1("4  Questions prospects ask")
    doc.table(
        ["Question", "Answer"],
        [
            ["Is this a custom configurator?",
             "No. It is the standard Revenue Cloud configurator with one component added to its screen. Rules, pricing, validation, Save & Exit - all native."],
            ["How do we add our products?",
             "Supply a 3D model per part and a spreadsheet of parts, positions and attribute effects. We load it as data. No code per product."],
            ["Where do the 3D models come from?",
             "From your CAD or design team as GLB files, or we build simplified models from drawings and dimensions. Low-polygon models load in under a second."],
            ["What if a part has no model yet?",
             "It still configures and prices; the viewer shows a labelled placeholder until the model is supplied."],
            ["Does it work on the customer's phone?",
             "The showroom link opens on a phone and the model rotates. The layout is desktop-first in this release."],
            ["Is the signature legally binding?",
             "It records name, email, time and the drawn signature against the quote. For a qualified e-signature, DocuSign or Adobe Sign plug in behind the same button."],
            ["Why did that click take two seconds?",
             "That is Revenue Cloud pricing and rules running - the same time the standard panel takes. Instant Pricing off keeps clicks fast; Update Prices once at the end."],
            ["Can the customer change the configuration?",
             "No. The showroom is read-only by design. They review, rotate and accept; changes go through the rep."],
            ["Can we brand the showroom?",
             "Yes - it is an Experience Cloud page in your org, with your domain, logo and theme."],
            ["How is it installed?",
             "A managed package, then a guided setup page. Credentials, the site and the document template are one-time admin steps it walks through."],
        ],
        widths=[2.0, 4.69],
    )


def part_trouble(doc):
    doc.h1("5  If something goes wrong")
    doc.table(
        ["What you see", "What it is", "Do this"],
        [
            ["The first Configure takes 10 seconds or more",
             "Revenue Cloud rebuilding caches after a product-metadata change.",
             "Warm the org before the audience arrives (checklist). Never deploy product metadata on demo day."],
            ["\"We couldn't retrieve the product and price information\"",
             "The pricing data has not been synced since a product was added.",
             "Setup, Salesforce Pricing Setup, Sync Pricing Data. Takes a few minutes. Then Configure again."],
            ["\"Your context has expired\"",
             "The configurator session idled too long (Revenue Cloud's own limit).",
             "Cancel and press Configure again. Nothing was lost that had been saved."],
            ["Prices show a dash",
             "Instant Pricing is off, so prices wait for a request.",
             "Press Update Prices. That is the intended flow."],
            ["The 3D panel is empty",
             "It waits for the configurator to publish the product, which takes a moment after the screen paints.",
             "Wait two seconds. If still empty after ten, reload the page; the panel says why if it cannot load."],
            ["A dot click shows \"Configuring one component\"",
             "Revenue Cloud is drilled into a component, so the model cannot change the bundle.",
             "Press Save or Cancel inside the component to return to the full product."],
            ["The passcode email never arrives",
             "The org sends 15 Apex emails a day, or the org-wide address is not verified.",
             "Create a link with the passcode switched off and continue. Mention the gate; do not fight the mail."],
            ["The showroom shows an older configuration",
             "The browser cached the page, or the quote was not saved.",
             "Confirm Save & Exit was pressed, then hard-refresh the incognito window. The page derives from the saved quote every time."],
            ["The showroom looks different from the internal viewer",
             "The Experience site serves the code built at its last Publish.",
             "Ask the admin to republish the site after any viewer change. Not something to fix mid-demo."],
            ["\"This quote has already been signed\" on a new link",
             "Signed-ness belongs to the quote, not the link.",
             "Expected. Create the new link with Request a new signature if you want the customer to sign again."],
        ],
        widths=[1.9, 2.2, 2.59],
    )
    doc.callout(
        "warn",
        "Never demo a configuration you have not clicked through yourself",
        "The org is shared. Before a prospect call, open the exact quote you will use, run steps 2 to 8 once, and generate the document once. "
        "If any of those misbehaves, use a fresh quote.")


def main():
    doc = Guide()
    doc.footer_page_numbers("Mosaic  ·  Demo Guide")
    cover(doc)
    part_before(doc)
    part_script(doc)
    part_features(doc)
    part_questions(doc)
    part_trouble(doc)
    doc.save(sys.argv[1] if len(sys.argv) > 1 else OUT)


if __name__ == "__main__":
    main()
