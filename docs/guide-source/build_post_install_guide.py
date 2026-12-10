#!/usr/bin/env python3
# Developed by Aadhar Agarwal
# Builds docs/Mosaic-Post-Install-Guide.docx, the click-by-click install and setup guide for the managed package.

import os
import sys

from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.shared import Inches, Pt

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_doc import BLUE, BODY_WIDTH, DARKBLUE, MUTED, Doc, fixed_layout, table_borders  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(REPO, "docs", "Mosaic-Post-Install-Guide.docx")

VERSION = "1.3.0.2"
PACKAGE_ID = "04tak0000010wHxAAI"
DATE = "10 December 2026"
INSTALL_URL = "https://login.salesforce.com/packaging/installPackage.apexp?p0=" + PACKAGE_ID
SANDBOX_URL = "https://test.salesforce.com/packaging/installPackage.apexp?p0=" + PACKAGE_ID


class Guide(Doc):
    # One setup step: why it matters, numbered clicks, and how to know it worked.
    def task(self, title, why, clicks, done):
        self.h3(title)
        t = self.d.add_table(rows=0, cols=2)
        t.alignment = WD_TABLE_ALIGNMENT.LEFT
        t.autofit = False
        fixed_layout(t, BODY_WIDTH)
        table_borders(t, "D6DAE0")
        for label, body in (("Why", why), ("Do", clicks), ("Done when", done)):
            cells = t.add_row().cells
            cells[0].width = Inches(1.0)
            cells[1].width = Inches(BODY_WIDTH - 1.0)
            lp = cells[0].paragraphs[0]
            r = lp.add_run(label)
            r.font.bold = True
            r.font.size = Pt(9)
            r.font.color.rgb = DARKBLUE
            items = body if isinstance(body, list) else [body]
            first = True
            for n, item in enumerate(items, start=1):
                par = cells[1].paragraphs[0] if first else cells[1].add_paragraph()
                first = False
                text = ("%d.  %s" % (n, item)) if isinstance(body, list) else item
                self._runs(par, text)
                for run in par.runs:
                    if run.font.size is None:
                        run.font.size = Pt(9.5)
                par.paragraph_format.space_after = Pt(2)
                par.paragraph_format.line_spacing = 1.1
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
    r = p.add_run("Post-Install Guide")
    r.font.size = Pt(34)
    r.font.bold = True
    r.font.color.rgb = DARKBLUE
    p = d.add_paragraph()
    r = p.add_run("How to install Mosaic in a Salesforce org and set it up, one click at a time. No Salesforce experience needed.")
    r.font.size = Pt(12)
    r.font.color.rgb = MUTED
    for _ in range(2):
        d.add_paragraph()
    doc.table(
        ["", ""],
        [
            ["Product", "Mosaic - 3D product configurator for Salesforce Revenue Cloud Advanced"],
            ["Package", "Managed package, namespace `MOSAIC_3D`, version %s" % VERSION],
            ["Install link", INSTALL_URL],
            ["Time needed", "About 90 minutes the first time, most of it waiting for Salesforce"],
            ["Who should do it", "A System Administrator of the org"],
        ],
        widths=[1.7, 4.99],
        show_header=False,
        zebra=False,
        border="DADCE0",
    )
    doc.p("Document date: %s" % DATE, size=9, color=MUTED)


def part_read_first(doc):
    doc.h1("1  Read this first")
    doc.p("Do the parts in order and do not skip a step. Every step says why it is needed, exactly what to click, and how to tell it worked.")

    doc.h2("1.1  Words used in this guide")
    doc.table(
        ["When the guide says", "It means"],
        [
            ["**Setup**", "Click the gear icon at the top right of Salesforce, then click **Setup**. A new tab opens; its address ends in "
             "**.my.salesforce-setup.com**, which is normal. If a **Guidance Center** panel opens on the right and covers the buttons, close it with its **X**."],
            ["**Quick Find**", "The search box at the top left of the Setup page. Type the page name there and click the result."],
            ["**App Launcher**", "The grid of nine dots at the top left of Salesforce. Click it and type an app or page name in its search box."],
            ["**Mosaic Setup page**", "The page this package installs to guide you. App Launcher, type **Mosaic Setup**, click it."],
            ["**Save**", "The Save button on the page you are on. Nothing is kept until you press it."],
        ],
        widths=[1.8, 4.89],
    )

    doc.h2("1.2  What you need before you start")
    doc.table(
        ["You need", "How to check"],
        [
            ["A Salesforce org with **Revenue Cloud Advanced** (Product Configurator, Salesforce Pricing and Document Builder)",
             "App Launcher, type **Product Configuration Flows**. If it is found, Revenue Cloud is there."],
            ["To be a **System Administrator** in that org",
             "Click your photo at the top right, then **Settings**. Or ask whoever manages Salesforce at your company."],
            ["About **2 MB of free data storage**",
             "Setup, Quick Find **Storage Usage**. Data Storage must show at least 2 MB free."],
            ["A real **email mailbox** you can open",
             "It sends the customer passcodes and must be verified once (step 4)."],
            ["**Digital Experiences** (Experience Cloud) allowed in the org",
             "Setup, Quick Find **Digital Experiences**. If you see **Settings** under it, it is available."],
        ],
        widths=[3.2, 3.49],
    )
    doc.callout(
        "tip",
        "Keep two browser tabs open",
        "Keep the **Mosaic Setup page** in one tab and **Setup** in another. The Mosaic Setup page checks your org live and shows a green "
        "**Done** badge for each finished step, so you always know where you are. Press **Re-check** on the page after each step.")


def part_install(doc):
    doc.h1("2  Install the package")
    doc.task(
        "2.1  Install Mosaic",
        "This puts the 3D viewer, the setup page, the showroom and everything else into your org.",
        [
            "Log in to the org where you want Mosaic.",
            "In the same browser, open the install link: %s (for a sandbox use %s)." % (INSTALL_URL, SANDBOX_URL),
            "Choose **Install for Admins Only**. Mosaic gives access to other users through a permission set later, in step 2.",
            "Tick the box that says you acknowledge installing a non-Salesforce application, if it appears.",
            "Click **Install**. If a window asks to approve third-party access, tick **Yes, grant access to these third-party web sites** and click **Continue**.",
            "If the page says the installation is taking a while, click **Done**. Salesforce emails you when it finishes, usually within 10 minutes.",
        ],
        "Setup, Quick Find **Installed Packages** lists **Mosaic** with namespace **MOSAIC_3D** and version %s." % VERSION)

    doc.task(
        "2.2  Open the Mosaic Setup page",
        "It checks your org and guides the remaining steps. Several steps are a single button on this page.",
        [
            "Refresh the browser tab so the new app appears.",
            "App Launcher, type **Mosaic Setup**, click it.",
            "Wait until the message **Checking this org...** disappears. Twelve steps are listed with a coloured badge each.",
        ],
        "You see the twelve steps. Some say **Done**, the rest say what to do. Leave this tab open.")


def part_setup(doc):
    doc.h1("3  Set it up")
    doc.p(
        "The steps below have the same numbers as the Mosaic Setup page. After each one, press **Re-check** on that page. "
        "Steps the page cannot check by itself have a **Mark as complete** button: press it once you have done the step.")

    doc.task(
        "Step 1  ·  Give yourself the Revenue Cloud licences",
        "The 3D configurator runs inside Revenue Cloud, so every user who opens it needs these two licences.",
        [
            "On the Mosaic Setup page, step 1, press **Assign to me**. This assigns **Product Configuration User** and **Revenue Cloud User** to you.",
            "For every other user who will configure quotes: Setup, Quick Find **Users**, click the user's name, scroll to "
            "**Permission Set License Assignments**, click **Edit Assignments**, tick **Product Configuration User** and **Revenue Cloud User**, click **Save**.",
        ],
        "Step 1 shows **Done**. It may already say Done when you arrive, if the licences were assigned before; then go straight to step 2. "
        "If it says neither licence exists, Revenue Cloud is not turned on in this org; contact Salesforce before continuing.")

    doc.task(
        "Step 2  ·  Give yourself the Configurator User permission set",
        "It unlocks the Mosaic app, the configuration fields on quotes, and the showroom link action.",
        [
            "On the Mosaic Setup page, step 2, press **Assign to me**.",
            "For every other user who will configure quotes: Setup, Quick Find **Users**, click the user's name, scroll to "
            "**Permission Set Assignments**, click **Edit Assignments**, move **Configurator User** to **Enabled Permission Sets**, click **Save**.",
        ],
        "Step 2 shows **Done**.")

    doc.task(
        "Step 3  ·  Let the org call itself (the callout credential)",
        "The 3D viewer and the demo data button use Salesforce's own Product Configurator API. That needs a key and a secret, "
        "which can never be shipped inside a package, so you create them once.",
        [
            "Setup, Quick Find **My Domain**. Copy the address under **Current My Domain URL** only up to **.my.salesforce.com**, "
            "leave out any words after it such as \"with partitioned enhanced domains\", and put **https://** in front, for example "
            "https://yourcompany.my.salesforce.com. This guide calls it YOUR-DOMAIN.",
            "Setup, Quick Find **Named Credentials**, open the **External Credentials** tab, click **Self Org API**, click **Edit**. "
            "**Identity Provider URL** holds the placeholder **replace-with-your-domain**. Change it to YOUR-DOMAIN followed by /services/oauth2/token. Click **Save**.",
            "Open the **Named Credentials** tab, click **Self Org API**, click **Edit**. Change the placeholder in **URL** to YOUR-DOMAIN with no slash at the end. Click **Save**.",
            "Setup, Quick Find **External Client App Manager**, click **New External Client App**. Enter a name such as **Mosaic Self Callout** and your email. "
            "Under **API (Enable OAuth Settings)** tick **Enable OAuth**. **Callback URL**: YOUR-DOMAIN. **OAuth Scopes**: add **Manage user data via APIs (api)**. "
            "Under **Flow Enablement** tick **Enable Client Credentials Flow**. Click **Create**.",
            "On the new app open the **Policies** tab, click **Edit**. Expand **OAuth Policies**, which starts folded, tick **Enable Client Credentials Flow** "
            "and set **Run As (Username)** to your own user. Click **Save**.",
            "Open the **Settings** tab, expand **OAuth Settings**, click **Consumer Key and Secret**. Salesforce may email you a code; enter it. "
            "Copy the **Consumer Key** and the **Consumer Secret** into a notepad.",
            "Setup, Quick Find **Named Credentials**, **External Credentials** tab, **Self Org API**. In **Principals** click the arrow beside "
            "**Self_Org_API_Principal**, click **Edit**. **Client ID**: the Consumer Key. **Client Secret**: the Consumer Secret. Click **Save**.",
            "Back on the Mosaic Setup page, step 3, press **Test callout**.",
        ],
        "**Test callout** answers **Callout succeeded - the credentials work.** If it says no client credentials user is enabled, repeat item 5, wait five minutes and test again. "
        "Access to the credential comes with the Configurator User permission set from step 2, so there is no mapping to add.")

    doc.task(
        "Step 4  ·  Verify an email address for passcodes",
        "Customer passcodes are emailed from this address. Without a verified one they never arrive.",
        [
            "Setup, Quick Find **Organization-Wide Addresses**. Under **User Selectable Organization-Wide Email Addresses** click **Add**.",
            "**Display Name**: your company name. **Email Address**: a real mailbox you can open.",
            "Tick **Allow All Profiles to Use this From Address**. Click **Save**.",
            "Open that mailbox, open the email from Salesforce and click the verification link.",
        ],
        "Step 4 shows **Done** after **Re-check**.")

    doc.task(
        "Step 5  ·  Create and publish the Virtual Showroom site",
        "The customer opens their 3D quote on this public page without any login.",
        [
            "Setup, Quick Find **Digital Experiences**, click **Settings**. If **Enable Digital Experiences** is not ticked, tick it, type a domain name, click **Save**, and click **OK** on the warning.",
            "Setup, Quick Find **All Sites**, click **New**. Choose **Build Your Own (LWR)**, click **Get Started**.",
            "**Name**: Virtual Showroom. **URL**: showroom (exactly this word). Click **Create**. Wait until Experience Builder opens.",
            "In Experience Builder, the Home page is open. Click each component already on the page and delete it (the bin icon) until the page is empty.",
            "Click the **Components** icon (lightning bolt) on the left, find **Virtual Showroom** under **Custom Components**, and drag it onto the box "
            "labelled **Column 1** under the page header, not onto the empty white area. A note that some components are blocked by the site's security level is normal. "
            "If **Something went wrong** appears, reload the page and drop it on **Column 1** again. The component then reads **This link is closed**, which is normal.",
            "Click the gear icon (**Settings**) on the left, **General**. Tick **Guest users can see and interact with the site without logging in**.",
            "On the same page click the guest profile link, named **Virtual Showroom Profile**; it opens in a new tab. On the profile page click **View Users**, then click **Site Guest User, Virtual Showroom**. "
            "Scroll to **Permission Set Assignments**, click **Edit Assignments**, move **Virtual Showroom Guest** to **Enabled Permission Sets**, click **Save**.",
            "Go back to the Experience Builder tab and click **Publish** at the top right, then **Publish** again in the **Publish your site?** window. Note the site address, "
            "for example https://yourcompany.my.site.com/showroom. You need the part before /showroom in step 6.",
            "Activate the site: Setup, Quick Find **All Sites**, click **Workspaces** beside **Virtual Showroom**, click **Administration**, then **Settings**. "
            "If **Status** is not **Active**, click **Activate** and confirm with **OK**. If it already says **Active** there is no Activate button and nothing to do.",
        ],
        "You receive a 'site published' email, **All Sites** shows the status **Active**, and step 5 shows **Done** after **Re-check**; if it does not, press **Mark as complete**. "
        "After any future upgrade of Mosaic, publish the site again.")

    doc.task(
        "Step 6  ·  Tell Mosaic where the showroom lives",
        "Showroom links are built from this address, so they do not open until it is set.",
        [
            "On the Mosaic Setup page, step 6, find the boxes **Showroom base URL** and **Link expiry (days)**. If only a **Set values** button shows, press it first.",
            "**Showroom base URL**: the site address from step 5 without /showroom and with no slash at the end, for example https://yourcompany.my.site.com.",
            "**Link expiry (days)**: 30.",
            "Click **Save**.",
        ],
        "Step 6 shows **Done** and the text **Base URL: ... | Expiry: 30 days**.")

    doc.task(
        "Step 7  ·  Register the 3D configurator flow",
        "Revenue Cloud only opens configurators that are registered, and the registration is a record no package can carry.",
        ["On the Mosaic Setup page, step 7, press **Register**.", "If the button then reads **Activate**, press it. Usually it does not."],
        "Step 7 shows **Done** and the text **Registered and Active.**")

    doc.task(
        "Step 8  ·  Load the demo product",
        "Creates the Medical Cart product, its accessories, attributes, prices and one demo quote, so you can try Mosaic straight away.",
        [
            "On the Mosaic Setup page, step 8, press **Load Demo Product Data**.",
            "Wait about half a minute. Each of the 18 scripts ticks off as it finishes. The last one also switches on Revenue Cloud's "
            "**Standard Attribute Based Adjustment** schedule, which is off in a new org, so cart prices can change with the chosen options.",
            "If a script fails, read its message, fix what it says (usually storage or step 3), and press the button again. Every script is safe to run twice.",
        ],
        "All 18 scripts show **Done** and step 8 shows **Done**. A quote named **Medical Cart Demo Quote** now exists. "
        "Script 17 is listed before script 16 on purpose.")

    doc.task(
        "Step 9  ·  Sync the pricing data",
        "Every new product needs this once before it can be configured or priced. Salesforce offers no way to do it automatically.",
        [
            "Setup, Quick Find **Salesforce Pricing Setup**. It sits under Feature Settings, Salesforce Pricing.",
            "In the **Sync Pricing Data** section click **Sync**. In **Are you sure you want to Sync?** click **Confirm**. It shows **Syncing pricing data...**; wait a few minutes. "
            "If **Sorry to interrupt / CSS Error** appears, click **Refresh**; the sync carries on.",
            "If there is no Sync button: Setup, Quick Find **Decision Tables**, open **Price Book Entry Decision Table**, click **Refresh**.",
            "On the Mosaic Setup page, step 9, press **Mark as complete**.",
        ],
        "Step 9 shows **Done**. Repeat the sync whenever you add or change products.")

    doc.task(
        "Step 10  ·  Put the Mosaic fields and button on the page layouts",
        "Packaged fields and buttons are not placed on your layouts automatically, so users cannot see them until you add them.",
        [
            "Setup, **Object Manager**, **Quote**, **Page Layouts**, click the layout your users use (usually **Quote Layout**).",
            "In the palette at the top click **Mobile & Lightning Actions** and drag **Create Showroom Link** into the **Salesforce Mobile and Lightning Experience Actions** "
            "section. If that section shows a message about predefined actions, click the wrench icon in it first.",
            "In the palette click **Related Lists** and drag **Files** onto the page. If **Files** is greyed out with the tooltip **This item is currently in use**, it is already there. Click **Save**.",
            "**Object Manager**, **Quote Line Item**, **Page Layouts**, open the layout in use. From **Fields** drag a **Section** onto the page, name it **3D Configuration**, "
            "and drag **Configured SKU**, **Configuration Payload** and **Configuration Snapshot Id** into it. If a **3D Configuration** section is already there, use it. "
            "Check that each field landed in that section and not in another one. Click **Save**.",
            "**Object Manager**, **Order Product**, **Page Layouts**, open the layout in use and add the same three fields the same way. Click **Save**.",
            "On the Mosaic Setup page, step 10, press **Mark as complete**.",
        ],
        "A quote shows the **Create Showroom Link** button and a **Files** list.")

    doc.task(
        "Step 11  ·  Give yourself Document Builder access",
        "The Generate PDF Document button stays hidden without this permission set.",
        [
            "If Document Builder is off: Setup, Quick Find **Document Builder**, turn it on.",
            "On the Mosaic Setup page, step 11, press **Assign to me**. This assigns **Document Builder User**.",
            "Assign **Document Builder User** to every other user who creates quote documents, the same way as in step 2.",
        ],
        "Step 11 shows **Done**.")

    doc.task(
        "Step 12  ·  Create the quote document template",
        "The quote PDF with the 3D drawing comes from this template. Salesforce cannot generate PDFs from a packaged template, so the page creates it in your org.",
        [
            "On the Mosaic Setup page, step 12, press **Create template**. It needs step 3 to be working. The step turns to **Marked complete** with no other message.",
            "Setup, Quick Find **Document Builder**. In the list of templates find **Mosaic Quote**.",
            "Click the down arrow at the end of the **Mosaic Quote** row, choose **Edit**, click **Activation...**. In **Activation: Mosaic Quote**, on the **ORG DEFAULT** tab, "
            "click **Assign**. The next screen shows **System Default** changing to **Mosaic Quote**; click **Save**.",
        ],
        "The Mosaic Setup page says **12 of 12 complete**.")

    doc.task(
        "Last  ·  Set the currency locale",
        "Prices on the quote document and in the showroom use the org's currency format.",
        [
            "Setup, Quick Find **Company Information**, click **Edit**.",
            "Set **Currency Locale** to the format you sell in, for example **English (United States) - USD**. Click **Save**. "
            "Salesforce asks you to confirm the change; confirm it.",
        ],
        "Prices on the demo quote show with the right currency symbol.")


def part_try(doc):
    doc.h1("4  Try it")
    doc.p("Ten minutes that prove every part works. If one item fails, see part 6.")
    doc.table(
        ["#", "Do this", "You should see"],
        [
            ["1", "App Launcher, **Quotes**, open **Medical Cart Demo Quote**.", "A quote with the Medical Cart on it."],
            ["2", "On the Medical Cart line click the row menu at the end of the row, **Configure**.", "The standard configurator on the left and the 3D cart on the right."],
            ["3", "Tick a few accessories in the list. Change **Cart Colour**.", "Each part appears on the cart; the colour changes."],
            ["4", "Press **Save Snapshot** in the 3D panel, then **Save & Exit**.", "**Snapshot saved**, then **Quote \"Medical Cart Demo Quote\" was updated.** and a new total."],
            ["5", "On the quote click **Generate PDF Document** (if you do not see it, open the down arrow **Show more actions** beside the buttons). "
             "The **Document Editor** opens with the Mosaic Quote template; click **Create PDF**.",
             "The editor shows the 3D cart under **Configured Build**; a PDF file is added to the quote."],
            ["6", "On the quote click **Create Showroom Link**, then **Get link**, then **Copy**. If the browser blocks the copy, select the link and copy it by hand.",
             "**Link created - send this to your customer.** and a **Valid until** date."],
            ["7", "Open the link in a private (incognito) browser window.", "The customer page with the 3D cart, the order summary and **Accept & sign**, with no login."],
        ],
        widths=[0.35, 3.3, 3.04],
    )


def part_after(doc):
    doc.h1("5  Every new user, and every upgrade")
    doc.h2("5.1  A new user who will configure quotes")
    doc.bullets([
        "Licences **Product Configuration User** and **Revenue Cloud User** (step 1).",
        "Permission set **Configurator User** (step 2).",
        "Permission set **Document Builder User** if they create quote documents (step 11).",
    ])
    doc.h2("5.2  After upgrading Mosaic to a newer version")
    doc.bullets([
        "Open the Virtual Showroom site in Experience Builder and click **Publish** again. The customer page keeps the old version until you do.",
        "Open the Mosaic Setup page and press **Re-check**. Anything new shows as a step to do.",
    ])
    doc.h2("5.3  Removing Mosaic")
    doc.p("Salesforce refuses to uninstall Mosaic while the org still uses its parts. Clear these first, then Setup, Quick Find "
          "**Installed Packages**, click **Uninstall** beside Mosaic. After a new install, redo steps 2, 3, 5, 6, 7, 8, 10 and 12.")
    doc.table(
        ["Uninstall says", "What to do"],
        [
            ["Configurator User or Virtual Showroom Guest is assigned to users",
             "Remove that permission set from every user, including **Site Guest User, Virtual Showroom** (as in step 2 and step 5)."],
            ["X3D_Configurator_Product_Config: the flow is still active",
             "App Launcher, **Product Configuration Flows**: delete the Mosaic entry and its product assignment. "
             "Then Setup, Quick Find **Flows**, open **X3D_Configurator_Product_Config** and click **Deactivate**."],
            ["Component is in use by Virtual Showroom",
             "Open the site in Experience Builder, delete the **Virtual Showroom** component from the Home page and click **Publish**."],
            ["Mosaic_Quote Lightning page references a component",
             "Setup, Quick Find **Document Builder**: on **Mosaic Quote** choose **Edit**, **Activation...**, remove the org default and save, "
             "then delete the template."],
        ],
        widths=[2.6, 4.09],
    )


def part_trouble(doc):
    doc.h1("6  If something does not work")
    doc.table(
        ["What you see", "What to do"],
        [
            ["Test callout: no client credentials user enabled", "Step 3 item 5: tick Enable Client Credentials Flow and set Run As. Wait five minutes and test again."],
            ["Test callout: the named credential might not exist", "Step 3 items 2 and 3: the URLs must be YOUR-DOMAIN. Save both again."],
            ["Configure: couldn't retrieve the product and price information", "Step 9: sync the pricing data and wait a few minutes."],
            ["The 3D panel stays empty or says no apex action is available", "That user is missing the Configurator User permission set (step 2)."],
            ["Load Demo Product Data fails with a storage error", "Free up data storage, then press the button again."],
            ["Script 18 fails: No attribute price adjustment schedule exists",
             "App Launcher, **Price Adjustment Schedules**: there must be one of type Attribute. If yours was deleted, create one with type **Attribute**, then press the button again."],
            ["No Create Showroom Link button or Files list on the quote", "Step 10, on the layout assigned to that user's profile (Object Manager, Quote, Page Layouts, Page Layout Assignment)."],
            ["The showroom link opens a Salesforce error page", "Step 5 is not published, or step 6 has the wrong base URL."],
            ["Experience Builder: Something went wrong, reading 'container'",
             "The component was dropped on the empty page. Reload and drop it on the **Column 1** box (step 5)."],
            ["The passcode email never arrives", "Step 4 address not verified. The org can also send only a limited number of such emails a day."],
            ["The quote document has no 3D picture", "Save Snapshot was not pressed in the 3D panel before Save & Exit."],
            ["Generate PDF Document button is missing", "Step 11 permission set, and step 12 template activated and set as org default."],
        ],
        widths=[2.6, 4.09],
    )


def main():
    doc = Guide()
    doc.footer_page_numbers("Mosaic  ·  Post-Install Guide")
    cover(doc)
    part_read_first(doc)
    part_install(doc)
    part_setup(doc)
    part_try(doc)
    part_after(doc)
    part_trouble(doc)
    doc.save(sys.argv[1] if len(sys.argv) > 1 else OUT)


if __name__ == "__main__":
    main()
