# Mosaic

A 3D product configurator for Salesforce Revenue Cloud Advanced, sold as a 2GP managed package by InfroProTech.
A Three.js viewer runs inside the native Revenue Cloud product configurator, so a rep builds a product part by part in 3D while
Revenue Cloud keeps every rule, price and quote line. The drawing then follows the deal onto the quote document, into a
customer-facing showroom link, and through e-signature.

## Latest release

|                                         |                                                                                     |
| --------------------------------------- | ----------------------------------------------------------------------------------- |
| Package                                 | Mosaic (`0Hoak0000006JJJCA2`), namespace `MOSAIC_3D`                                |
| Version                                 | **1.3.0.2**, released 2026-12-10, subscriber package version `04tak0000010wHxAAI`   |
| Install (production, Developer Edition) | https://login.salesforce.com/packaging/installPackage.apexp?p0=04tak0000010wHxAAI   |
| Install (sandbox)                       | https://test.salesforce.com/packaging/installPackage.apexp?p0=04tak0000010wHxAAI    |
| Earlier releases                        | 1.0.0.1, 1.1.0.1, 1.2.0.1 (`04tak000000h6TZAAY`); 1.3.0.1 is a beta, never released |

Next versions are `1.4.0.NEXT` with `ancestorVersion` HIGHEST (see `sfdx-project.json`). Patch versions are not enabled, so every
release bumps the minor number.

## Orgs

| Purpose                                          | Alias                 | Username                       | Notes                                                                                                                          |
| ------------------------------------------------ | --------------------- | ------------------------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| Namespace org (owns `MOSAIC_3D`)                 | `mosaicPackaging`     | `aadhar.packaging@mosaic.com`  | Linked to the Dev Hub                                                                                                          |
| Dev Hub (owns the package, builds every version) | `ipt-2`               | `aadhar.2@ipt.com`             | 6 package builds per rolling 24 hours                                                                                          |
| Development org and Org Shape source             | `RCA_ORG`             | `aadhar@ipt.com`               | Org ID `00Dhg0000040HPx`; never deploy `namedCredentials/`, `externalCredentials/` or the namespaced permission set here       |
| Install test scratch org                         | `mosaic-install-test` | scratch org on `ipt-2`         | Expires 2027-01-09; holds the 1.3.0.1 beta                                                                                     |
| Demo org (Developer Edition)                     | `MOSAIC_DEMO`         | `mosaic.demo@infroprotech.com` | https://infroprotech4-dev-ed.develop.my.salesforce.com, Org ID `00Dhg000009Hsrd`; 1.3.0.2 installed and set up; log in monthly |

Passwords and credential secrets are never stored in this repository.

## Documents

| File                                                             | For                                                                             |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| `docs/Mosaic-Post-Install-Guide.docx`                            | Client admins: install and set up the package click by click, try it, remove it |
| `docs/Mosaic-Demo-Guide.docx`                                    | Presenters: the step-by-step prospect demo in the demo org                      |
| `docs/3D-Configurator-Handbook.docx`                             | Architecture, product onboarding and the operations runbook                     |
| `docs/Client-Onboarding-Handbook.docx` and `docs/client-intake/` | To give a client: the questions and worksheets for a new product line           |
| `docs/Product-Handoff-Spec.docx`                                 | Build team: what a supplier must hand over and in which format                  |
| `docs/README.md`                                                 | Which document to open for which question                                       |
| `scripts/demo/README.md`                                         | Setting up a demo org                                                           |
| `CLAUDE.md`                                                      | Architecture decisions, deviations from the design and the full build history   |

The Word guides are generated; edit the sources in `docs/guide-source`, never the .docx files:

```
python docs/guide-source/build_post_install_guide.py
python docs/guide-source/build_demo_guide.py
python docs/guide-source/build_doc.py
```

They need Python 3.12 with `python-docx` and `pillow`. The demo guide reads its screenshots from `docs/demo-guide/screenshots`.

## Repository layout

| Path                                    | Contents                                                                                                                                                                |
| --------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `force-app/main/default`                | Package source: Apex, LWC, objects, fields, permission sets, the configurator flow, credentials, static resources, the Medical Cart 3D assets and the demo data scripts |
| `config/project-scratch-def-shape.json` | Scratch definition built from the Revenue Cloud Org Shape; used to build package versions                                                                               |
| `config/project-scratch-def.json`       | Plain scratch definition                                                                                                                                                |
| `lib/threejs-r128`                      | The three.js source the `threejs` static resource is built from                                                                                                         |
| `docs`                                  | The guides, the handbooks and their sources                                                                                                                             |
| `scripts/demo`                          | Demo org notes                                                                                                                                                          |

Org-specific configuration (the Experience site, page layouts, the External Client App, the Document Builder template) is not in
the package; the Mosaic Setup page creates or explains each one in the subscriber org.

## Common tasks

Tests (development org only):

```
sf apex run test -o RCA_ORG -l RunLocalTests -w 30
npm run test:unit
```

New package version and release:

```
sf org create shape -o RCA_ORG
sf package version create -p Mosaic --definition-file config/project-scratch-def-shape.json --code-coverage --installation-key-bypass --wait 90 -v ipt-2
sf package version promote -p <04t id> -v ipt-2
```

Recreate the Org Shape first only when the build fails with SH-0003, which happens after a Salesforce release (CLI 2.161 or later).

Install in an org: `sf package install -p <04t id> -o <alias> --security-type AdminsOnly --wait 30`, then follow part 3 of the
Post-Install Guide. A beta version cannot be upgraded; part 5.3 of the guide covers uninstalling.

## Development rules

Every Apex class and LWC starts with the developer header and a one-line description; comments are single lines; code is formatted
with Prettier (`npm run prettier`) and linted with ESLint (`npm run lint`). The viewer only displays: Revenue Cloud stays the authority
for rules, prices and quote lines, and product data lives in custom metadata, never in viewer code. Full rules and conventions: `CLAUDE.md`.
