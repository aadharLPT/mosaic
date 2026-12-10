# Mosaic demo org

A permanent Developer Edition org with the released package and one demo quote, used to show Mosaic to prospective clients.
The current one is `MOSAIC_DEMO` (`mosaic.demo@infroprotech.com`). The demo itself is in `docs/Mosaic-Demo-Guide.docx`.

## Set up a demo org (about 90 minutes)

1. Use an org with Revenue Cloud Advanced (Product Configurator, Salesforce Pricing, Document Builder) and log in with the CLI:
   `sf org login web -a MOSAIC_DEMO`
2. Install the released package, as a client would:
   `sf package install -p 04tak0000010wHxAAI -o MOSAIC_DEMO --security-type AdminsOnly --no-prompt --wait 30`
3. Follow part 3 of `docs/Mosaic-Post-Install-Guide.docx`, steps 1 to 12, then run part 4 "Try it" once.
   Step 8 (**Load Demo Product Data**) creates the Medical Cart, its accessories, prices and the quote **Medical Cart Demo Quote**.
   Every seed script is safe to run twice.

What the data contains:

| Data                                                   | Purpose                                           |
| ------------------------------------------------------ | ------------------------------------------------- |
| Medical Cart with 18 accessories, bins and kits        | The configurable product shown in 3D              |
| Price book entries and the attribute price adjustments | Prices that change with the chosen options        |
| Quote **Medical Cart Demo Quote**                      | The only quote in the org; every demo starts here |

## Keep it clean

- Keep exactly one quote. Delete extra quotes, orders and showroom links after a demo.
- Products tied to assets cannot be deleted; set them inactive instead.
- Never deploy source into the demo org; it runs the released package only.
- Log in once a month so the Developer Edition is not deactivated.
