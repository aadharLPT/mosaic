# Mosaic - 3D product configurator for Salesforce Revenue Cloud

Developed by Aadhar Agarwal.

A Three.js viewer that runs inside the native Revenue Cloud Advanced product configurator, so a rep builds a product part by part in 3D
while Revenue Cloud keeps every rule, price and quote line. The drawing then follows the deal onto the quote document, into a
customer-facing showroom link, and through e-signature.

## Layout

```
force-app/    all metadata: Apex, LWC, objects, fields, layouts, record pages, permission sets, flow, the External Client
              App, the Virtual Showroom site, static resources and the Medical Cart demo product setup scripts
config/       scratch org definitions
lib/          three.js r128 source the threejs static resource is built from
```

---

# Installation guide

Follow the parts in order. "Setup" always means the gear icon (top right in Salesforce) > **Setup**, then type the page name in
the **Quick Find** box on the left. Allow about an hour the first time.

## Part A - What you need

1. A Salesforce org with **Revenue Cloud Advanced** (Product Configurator, Salesforce Pricing and Document Builder turned on).
   A Developer Edition org with Revenue Cloud works.
2. You are a **System Administrator** in that org.
3. At least **2 MB of free data storage** (Setup > Quick Find **Storage Usage**). The demo product and its pricing rules need about that,
   and a Developer Edition org only has 5 MB in total.
4. On your computer: [Git](https://git-scm.com/downloads), [Node.js](https://nodejs.org) (LTS) and the
   [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli). Check with `git --version`, `node --version`, `sf --version`.

## Part B - Find your org's address (My Domain)

1. In Salesforce: Setup > Quick Find **My Domain**.
2. Copy **Current My Domain URL**, for example `https://yourcompany.my.salesforce.com`. This document calls it **YOUR-DOMAIN**.

## Part C - Download the code and make four edits

```
git clone https://github.com/aadharLPT/RCA-3D-Configurator.git
cd RCA-3D-Configurator
```

Open the folder in any text editor (VS Code is easiest) and change these files. Paths start at `force-app/main/default/`.

| # | File | Change |
| --- | --- | --- |
| 1 | `namedCredentials/Self_Org_API.namedCredential-meta.xml` | Replace `https://replace-with-your-domain.my.salesforce.com` with YOUR-DOMAIN |
| 2 | `externalCredentials/Self_Org_API.externalCredential-meta.xml` | Replace `https://replace-with-your-domain.my.salesforce.com` with YOUR-DOMAIN (keep `/services/oauth2/token` on the end) |
| 3 | `sites/Virtual_Showroom.site-meta.xml` | Replace both `aadhar@ipt.com` with **your Salesforce username** |
| 4 | `digitalExperiences/site/Virtual_Showroom1/sfdc_cms__site/Virtual_Showroom1/content.json` | Delete the whole line that contains `"geoBotsAllowed"` (and the comma before it if it becomes the last line) |

Also in `networks/Virtual Showroom.network-meta.xml`, change `emailSenderAddress` to your own email.

Before edits 3 and 4: Setup > Quick Find **Digital Experiences** > **Settings** > tick **Enable Digital Experiences**, pick a domain
name, Save. Without this the showroom site cannot be deployed.

## Part D - Deploy

```
sf org login web -a myorg
npm install
sf project deploy start -o myorg --source-dir force-app --test-level NoTestRun
sf apex run test -o myorg --wait 30
```

- The login command opens a browser; log in to your org.
- The deploy should end with **Status: Succeeded**. The tests should show 160 passing.
- `NoTestRun` works in Developer Edition orgs and sandboxes. Do not use `RunLocalTests`: it also counts the org's own classes and
  can stop at 74% coverage although every test passes.

## Part E - Give yourself access

Setup > Quick Find **Users** > click your name.

1. **Permission Set License Assignments** > **Edit Assignments** > tick **Industries Configurator** and **Revenue Lifecycle
   Management User** (names may read slightly differently) > Save.
2. **Permission Set Assignments** > **Edit Assignments** > add these three > Save:
   - **Configurator User**
   - **Product Configurator API User**
   - **Self Org API Principal Access**
3. Also add **Document Builder User** if it is in the list.

Repeat for every user who will configure quotes.

## Part F - Connect the org to itself (the callout credential)

The 3D viewer and the demo-data button call Salesforce's own Product Configurator API. That needs a key and secret which can never be
stored in code, so you create them once by hand.

**F1. Turn on the app's login flow**

1. Setup > Quick Find **External Client App Manager** > open **Self Org Client**.
2. **Settings** tab > **OAuth Settings** > **Edit**:
   - Callback URL: YOUR-DOMAIN
   - OAuth Scopes: **Manage user data via APIs (api)**
   - Under Flow Enablement tick **Enable Client Credentials Flow**
   - Save.
3. **Policies** tab > **Edit** > under OAuth Policies tick **Enable Client Credentials Flow** and set **Run As** to your own user > Save.
4. Back on **Settings** > **OAuth Settings** > **Consumer Key and Secret** > **Manage Consumer Details** (it may email you a code).
   Copy the **Consumer Key** and **Consumer Secret** somewhere safe for the next step.

If Self Org Client is missing or will not save, create a new one with **New External Client App** and the same settings.

**F2. Paste the key and secret**

1. Setup > Quick Find **Named Credentials** > **External Credentials** tab > **Self Org API**.
2. Check **Identity Provider URL** reads `YOUR-DOMAIN/services/oauth2/token`. Edit it if not.
3. **Principals** section > **Self_Org_API_Principal** > **Edit**:
   - Client ID: the Consumer Key
   - Client Secret: the Consumer Secret
   - Save. Authentication Status should read **Configured**.
4. **Permission Set Mappings** on the same page must list **Self Org API Principal Access** (or Configurator User). If empty, click
   **New** and add it with principal Self_Org_API_Principal.
5. **Named Credentials** tab > **Self Org API** > check the URL is YOUR-DOMAIN (no slash at the end).

**F3. Test it**

App Launcher (the 9 dots, top left) > search **Mosaic Setup** > open it > find the credentials step > press **Test callout**.
Green means it works. If it says "no client credentials user enabled", re-check F1 step 3, wait five minutes and test again.

## Part G - Email for showroom passcodes

1. Setup > Quick Find **Organization-Wide Addresses** > **Add**.
2. Display Name: your company. Email: a real mailbox you can open. Tick **Allow All Profiles to Use this From Address**. Save.
3. Open that mailbox and click the verification link.

## Part H - Publish the customer showroom

1. Setup > Quick Find **All Sites** > **Virtual Showroom** > **Builder**.
2. In the builder: gear icon (**Settings**) > **General** > tick **Guest users can see and interact with the site without logging in**.
3. On the same page click the **Guest User Profile** link (Virtual Showroom Profile) > **View Users** > open the guest user >
   **Permission Set Assignments** > **Edit Assignments** > add **Virtual Showroom Guest** > Save.
4. Back in the builder, press **Publish**. Note the site address shown, for example `https://yourcompany.my.site.com/showroom`.

## Part I - The custom setting record (showroom link settings)

1. Setup > Quick Find **Custom Settings** > **Configurator Admin** > **Manage**.
2. Under **Default Organization Level Value** click **New** (or **Edit** if one exists) and fill in:

| Field | Value |
| --- | --- |
| Virtual Showroom Base URL | The site address from Part H **without** `/showroom` and with no slash at the end, e.g. `https://yourcompany.my.site.com` |
| Showroom Link Expiry (Days) | `30` |
| Enable Placement Mode | Leave unticked. Tick it only to show the admin "Arrange" tool for positioning 3D parts |
| Completed Manual Steps | Leave blank (the Mosaic Setup page fills it) |

3. Save. The same values can also be entered from the Mosaic Setup page's base URL step.

## Part J - Load the demo product

All on the **Mosaic Setup** page (App Launcher > Mosaic Setup):

1. **Register the configurator flow** step > press **Register**.
2. **Load the demo product data** step > press **Load Demo Product Data**. It runs 18 scripts (about half a minute) and creates the
   Medical Cart product, its accessories, attributes, prices, attribute-based pricing rules and a quote called
   **Medical Cart Demo Quote**. Every script is safe to run again if one fails.
3. Setup > Quick Find **Salesforce Pricing Setup** > **Sync Pricing Data** > **Sync**. Wait a few minutes. Until this runs, Configure
   says it "couldn't retrieve the product and price information".

## Part K - Quote document template

1. Setup > Quick Find **Document Builder**. If it is off, turn it on.
2. Open the template **Mosaic Quote** > **Activate** > **Assign as Org Default** > Save. (If it is not listed, press **Create template**
   on the Mosaic Setup page first.)

## Part L - Try it

1. App Launcher > **Quotes** > open **Medical Cart Demo Quote**.
2. On the Medical Cart line, click the row menu > **Configure**. The 3D model appears beside the native options; tick options and
   watch them appear on the model.
3. Turn the model to the angle you want the customer to see and press **Save Snapshot** in the viewer's header. This picture is what
   prints on the quote PDF and shows in the showroom; it is never taken automatically, so a quote without it has no drawing.
4. **Save & Exit**, then on the quote press **Generate Quote Document** for the PDF with the 3D drawing, or **Create Showroom Link**
   for a customer link.

## What is not in the code, and where it comes from

| Not in Git | Recreated by |
| --- | --- |
| Products, prices, attributes, demo quote | Part J (Load Demo Product Data) |
| Consumer Key / Secret | Part F |
| Configurator Admin custom setting values | Part I |
| Permission set assignments | Part E |
| Org-wide email address | Part G |
| Quotes, signatures, snapshots and showroom links from the original org | Not needed; create new ones in Part L |

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Deploy fails on `Virtual_Showroom` or `geoBotsAllowed` | Part C edits 3 and 4 were missed |
| Deploy fails on the site or network | Digital Experiences is not enabled (Part C) |
| Test callout: "no client credentials user enabled" | Part F1 step 3, then wait five minutes |
| Configure: "couldn't retrieve the product and price information" | Part J step 3 (Sync Pricing Data) |
| 3D panel empty or "No apex action available" | Part E permission sets not assigned to that user |
| Showroom link opens a Salesforce error | Part H not published, or Part I base URL wrong |
| Passcode email never arrives | Part G address not verified |
| No Create Showroom Link button or Files list on the quote | Your profile uses a different Quote layout: Setup > Object Manager > Quote > Page Layouts > **Page Layout Assignment** > assign **Quote Layout** to your profile |
| Quote PDF has no 3D picture | Save Snapshot was not pressed in the viewer (Part L step 3) |
| Load Demo Product Data fails with a storage error | Free up data storage (Part A) and press the button again |

## Developer commands

```
sf project deploy start -o <alias>   deploy to an org
sf apex run test -o <alias>          Apex tests
npm run test:unit                    Jest
npm run lint                         ESLint
npm run prettier                     format
```
