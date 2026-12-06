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

## Install into your own org

### 1. Org prerequisites

- Revenue Cloud Advanced with Product Configurator, Salesforce Pricing and Document Builder enabled.
- Digital Experiences enabled (Setup > Digital Experiences > Settings), for the Virtual Showroom site.
- Salesforce CLI installed and the org authorised: `sf org login web -a <alias>`.

### 2. Two edits before deploying (the site files carry values from the source org)

- `force-app/main/default/sites/Virtual_Showroom.site-meta.xml`: set `siteAdmin` and `siteGuestRecordDefaultOwner` to your own
  username.
- `force-app/main/default/digitalExperiences/site/Virtual_Showroom1/sfdc_cms__site/Virtual_Showroom1/content.json`: delete the
  `"geoBotsAllowed"` line.
- `force-app/main/default/networks/Virtual Showroom.network-meta.xml`: set `emailSenderAddress` to your own email.

If you do not need the customer showroom, skip these edits and deploy without the `sites`, `networks`, `digitalExperiences` and
`digitalExperienceConfigs` folders instead.

### 3. Deploy

```
sf project deploy start -o <alias> --source-dir force-app --test-level NoTestRun
sf apex run test -o <alias> --wait 30
```

Use `NoTestRun` in a Developer Edition org or sandbox. All 160 Apex tests pass, but `RunLocalTests` also counts the org's own
classes and can fall just under the 75% org-wide coverage gate.

### 4. After deploying

Open **App Launcher > Mosaic Setup**. The page checks the org live and walks through every remaining step, in order:

1. Assign the permission set licences and the `Configurator_User`, `Product_Configurator_API_User` and
   `Self_Org_API_Principal_Access` permission sets.
2. Callout credentials: open External Client App **Self Org Client**, enable the Client Credentials flow with a Run As user, copy its
   Consumer Key and Secret into External Credential **Self Org API** (principal), and set the Named Credential **Self_Org_API** URL
   and the External Credential token URL to your own My Domain. Press **Test callout** on the setup page to confirm.
3. Org-wide email address (verified, "Allow All Profiles") so showroom passcodes are delivered.
4. Publish the Virtual Showroom site, assign the **Virtual Showroom Guest** permission set to its guest user, and save the site URL
   in the setup page's showroom base URL step.
5. Register the configurator flow (one button on the setup page).
6. **Load Demo Product Data** - creates the Medical Cart products, attributes, component groups, prices, attribute-based pricing
   rules and a demo quote.
7. Setup > Salesforce Pricing Setup > **Sync Pricing Data**, so the new products price and configure.
8. Activate the **Mosaic Quote** Document Builder template and assign it as org default.

Then open the demo quote, click **Configure** on the Medical Cart line, and the 3D model appears beside the native options.

### What does not travel with the code

Org records (quotes, signatures, snapshots, showroom links), custom setting values and credential secrets. The setup page and the
demo-data button recreate everything needed to run the demo.

## Commands

```
sf project deploy start -o <alias>   deploy to an org
sf apex run test -o <alias>          Apex tests
npm run test:unit                    Jest
npm run lint                         ESLint
npm run prettier                     format
```
