# CLAUDE.md — 3D Configurator Add-On for Salesforce Revenue Cloud

## What this project is

A **generic, product-agnostic 3D configurator add-on** for native Salesforce Revenue Cloud
Advanced (RCA / Agentforce Revenue Management). A Three.js viewer embeds inside the native
RCA product configurator so a sales rep configures a product visually while RCA remains the
sole authority for rules, pricing, and quoting.

**This is a reusable demo/accelerator asset, not a single-client delivery.** It will be
demoed to multiple prospects and may later be packaged for AgentExchange. Every design
decision must favour genericity over convenience.

Source documents (read once, then rely on this file):

- `docs/RCA-3D-Configurator-Technical-Design.docx` — module-by-module TDD, 10 epics
- `docs/RCA-3D-Configurator-Diagrams.html` — user journeys + sequence diagrams
- `docs/RCA-3D-Configurator-Backlog.xlsx` — epics, stories (S0.1…S10.2), tasks with build
  specs, **Metadata Dictionary**, sprint plan, DoR/DoD, RAID log
- `docs/org-recon.md` — Gate 0 findings for `RCA_ORG` (written 2026-08-18)

The **Metadata Dictionary** the TDD refers to is the tab of that name in the backlog
`.xlsx`. It is not missing — every field spec (`Configurator_Asset__mdt`,
`Showroom_Token__c`, quote-line fields, permission sets) is there. Read it before creating
any object or field.

## Project layout (from 2026-12-10: ONE project, the managed package)

**This folder is the only codebase. It builds the managed package `Mosaic`, namespace `MOSAIC_3D`,
on Dev Hub `ipt-2` (Package2 `0Hoak0000006JJJCA2`).** The unlocked package and the separate
`IPT_Revenue_Project_Managed` copy are retired. Older sections below that mention "both folders",
"sync to the managed copy" or the unlocked package describe history, not the current layout.

- Folder on the current laptop: `C:\Users\aadha\Documents\infroprotech\mosaic` (git repo).
- `sfdx-project.json`: namespace `MOSAIC_3D`, API 66.0, next version `1.4.0.NEXT` (minor bumps only; 1.3.0.2 is the latest release). Demo org: `MOSAIC_DEMO`.
- `force-app` holds packaged metadata only. Org-only configuration of `RCA_ORG` (Experience site,
  network, page layouts, flexipages, org settings, External Client App, extra permission sets)
  was removed from source on 2026-12-10; it still lives in `RCA_ORG` and in git history, and a
  subscriber creates it through the setup guide and the post-install guide.
- Two namespace-only lines carry the prefix by hand: the principal in
  `Configurator_User.permissionset-meta.xml` (`MOSAIC_3D__Self_Org_API-...`) and the
  `ManagedByNamespace = SubscriberMode` parameter on the Named Credential. **Never deploy
  `permissionsets/Configurator_User`, `namedCredentials/` or `externalCredentials/` to `RCA_ORG`**:
  it has no namespace and keeps its own copies.
- Deploying to `RCA_ORG` from this folder works as before for classes, LWC, triggers, objects,
  custom metadata and static resources.

---

## Non-negotiable invariants

Violating any of these is a bug, even if the feature works:

1. **The viewer is a view/input layer only.** Zero constraint logic, zero pricing logic,
   zero eligibility logic in JavaScript. Ever. RCA validates every selection; its returned
   state is authoritative and the scene re-renders _from that response_, never from
   optimistic local state.
2. **Single seam.** All RCA coupling lives in `configuratorBridge`. No other component,
   Apex class, or LWC calls an RCA API directly. If you're tempted to add a second caller,
   widen the bridge instead.
3. **No hardcoded product data.** No product names, SKUs, option codes, slot counts, or
   asset URLs in Apex or JS. Everything comes from `Configurator_Asset__mdt` via the
   viewer-config JSON. Adding a product line must be metadata authoring only.
4. **No client names anywhere.** Not in comments, test data, static resources, or sample
   metadata. This asset gets shown to competing prospects.
5. **Response-driven rendering.** Every Business API response returns the full updated
   instance state. Parse it once in a single `parseInstance()` function and derive
   everything from it. No partial/incremental tree updates.
6. **Guest surfaces expose allowlisted projections only.** Virtual Showroom returns a
   `ShowroomView` DTO — never a raw `Quote` or `QuoteLineItem`.

---

## RCA facts that are NOT in your training data

Confirmed against `RCA_ORG` on 2026-08-18 — see `docs/org-recon.md` for evidence and the
commands to re-run. Re-verify in any new target org.

### The integration seam is a cloned Screen Flow, not a component extension point

**Confirmed.** The managed flow `ProductConfig` ("Default Product Configurator Flow") exists,
is active, and has `IsTemplate = true` — the Save As clone pattern. There is no component
extension point. Note that the TDD and diagrams say "extension point" throughout and story
S0.1 treats it as open research; in this org that question is already answered, so S0.1
collapses to _verifying_ the clone pattern end to end.

The native RCA configurator UI is a Salesforce-managed **Screen Flow template**. Its inner
option-group LWCs are sealed black boxes — you cannot configure their columns or behaviour,
only replace them wholesale. The supported pattern is the **Third-Party Configurator**:

1. App Launcher → Flows → find the managed **Product Configurator** screen flow → **Save As**
2. In the clone, open the main screen element (`S01_ProductConfiguratorUI`)
3. Keep the standard components (Data Manager, Product Header, Attributes Panel,
   Transaction Header, Pricing Summary, Footer). Add or replace only what's needed —
   for us, inject `product3dViewer` alongside the standard option groups
4. App Launcher → **Product Configuration Flows** → New → enter the cloned flow's API name,
   set `Active = true`, leave `Default` unchecked
5. App Launcher → **Product Configuration Flow Assignment** → assign to the demo product
   or its product classification

Our LWC therefore targets `lightning__FlowScreen`.

**Gate 1 confirmed live 2026-08-18** — see `docs/spike-extension-point.md` for full findings.
A `lightning__FlowScreen` LWC does render inside the cloned flow, embedded in the real native
configurator UI (verified via a throwaway probe component, `configuratorContextProbe`,
launched by clicking Configure on a Quote line). Key facts that change how the bridge must be
built:

- **Configurator context arrives as one Apex-typed variable, not several scalars.** The clone
  declares a single input variable `configuratorContext` of type
  `ProductConfig.ConfiguratorContext`. Dot-walk into it for individual fields:
  `configuratorContext.contextId`, `.transactionId`, `.transactionLineId`,
  `.currentTransactionLineId`, `.transactionLineGroupId`, `.parentName`, `.origin`,
  `.userContext`, `.addedNodes`, `.explainabilityEnabled`. **There is no `productId` field on
  this object** — resolve the product being configured via `get-instance` instead, not from
  launch context.
- **`transactionId` is a `Quote` Id** (confirmed by the `0Q0` key prefix in a live capture).
  In RCA's configurator vocabulary, "the transaction" _is_ the Quote for this launch path — no
  extra lookup needed to resolve it.
- **`transactionLineId` is not always a persisted record Id — confirmed both ways.** Adding a
  new (unsaved) product: a synthetic reference like `ref_15417778_87a5_43b4_8f1f_1f386265c204`.
  Reopening Configure on an already-saved line: a real `QuoteLineItem` Id (`0QL` prefix), e.g.
  `0QLhg000000C5S9GAK`. `configuratorBridge` must branch on which shape it has — they address
  a node differently against the Business API. `currentTransactionLineId` tracks the same
  thing: null on add, populated (and equal to `transactionLineId`) on reconfigure.
- **`contextId` is null in the launch-time flow variable in _every_ scenario tried — add and
  reconfigure alike.** This rules out "it's just not created yet for a new add." Current best
  read: `configuratorContext.contextId` is never populated at screen-render time at all; the
  real session/instance id is set later, asynchronously, once the Data Manager component runs
  its own `load-instance` call — after our probe's one-time snapshot. **Practical consequence:
  don't read a context/instance id off the flow's launch variables. Get it from the
  `load-instance`/`get-instance` response directly** — that's Gate 2's job.

### Product Configurator Business APIs are the bridge's backend

**RESOLVED 2026-08-22 — the `IHeadlessConfiguratorFamily` gate below is now open in `RCA_ORG`.**
Root cause was never Edition, Permission Set, or Permission Set License (all three already
assigned, on both a Developer Edition org and a separately-tested fully-licensed org, made no
difference). The actual gate is a granular **User Permission** checkbox inside a Permission
Set's "User Permissions" tab — **"Product Configurator API User"** (API name
`HeadlessConfiguratorUser`, field `PermissionsHeadlessConfiguratorUser` on the `PermissionSet`/
`Profile` objects). This is a different grant layer than `PermissionSetAssignment` /
`PermissionSetLicenseAssign` and doesn't surface in queries against those objects — has to be
checked/added via the permission set's own "User Permissions" related list in Setup, or by
querying `PermissionSet.PermissionsHeadlessConfiguratorUser`. Assigned to `aadhar@ipt.com` in
`RCA_ORG` on 2026-08-22; confirmed live immediately after via direct REST test — all nine
actions below now return `201` instead of `403`. **Everything below this point that describes
the gate, the stateless-workaround architecture built to route around it, and the "Net Gate 5
position" is now historical context, not the current constraint** — kept because it explains
_why_ the QuoteLineItem-persistence workaround exists, but Gate 6 onward should build against
the real `load-instance`/`add-nodes`/`save-instance` flow instead of extending that workaround.
See `docs/spike-bridge-business-api.md`'s "RESOLVED" addendum for the full verification.

Headless Connect REST endpoints under `/connect/cpq/configurator/actions/`. Nine actions are
documented (`load-instance`, `get-instance`, `set-instance`, `add-nodes`, `update-nodes`,
`delete-nodes`, `set-product-quantity`, `save-instance`, `configure`) — historically **only
`configure` worked in `RCA_ORG`**, until the fix above.

**Confirmed live 2026-08-18 — see `docs/spike-bridge-business-api.md` for the full spike.**
`load-instance`, `get-instance`, `add-nodes`, `save-instance` (and presumptively the rest of
that family) all return `403 FUNCTIONALITY_NOT_ENABLED: [IHeadlessConfiguratorFamily]` for the
running user, despite `enableProductConfigurator = true` and every documented permission
set/permission set license (`IndustriesConfiguratorPlatformApi`,
`RevLifecycleManagementProductAndPriceConfigurationApi`, `IndustriesConfiguratorPsl`) already
assigned. Read as a licensing/provisioning gap in this Developer Edition org (the native
in-app configurator works fine — that's a different capability), not something fixable via
Setup toggles found so far.

> **SUPERSEDED 2026-08-22 — do not build from this section.** It was written while the stateful
> endpoints were 403-gated. That gate is fixed, and the full `load-instance`/`add-nodes`/
> `update-nodes`/`delete-nodes`/`save-instance` flow is now confirmed working end to end. See
> **Gate 5.5 → "Spike RESOLVED 2026-08-22"** for the correct payload shapes. `configure` remains
> useful as a one-shot read (it is the only action accepting `returnProductCatalogData: true`),
> but it is **not** "the only endpoint the bridge needs", and the stateless/single-shot
> limitations described below do not apply to the real stateful family.

**`configure` is not gated, and it turns out to be the only endpoint the bridge needs.** Per
the official Revenue Lifecycle Management Developer Guide, `configure` accepts `addedNodes` /
`updatedNodes` / `deletedNodes` arrays in the same call — it _is_ load + add + update + delete

- rule execution + pricing, all in one. `configuratorBridge`'s `RcaBridge` implementation
  should funnel every operation through one `callConfigure(payload)` primitive, not six
  different endpoint callers:

```json
{
  "transactionId": "0Q0...",
  "transactionLineId": "0QL...",
  "transactionContextId": "<from previous response, omit on first call>",
  "contextResponseType": "Full",
  "configuratorOptions": { "executePricing": true, "returnProductCatalogData": true, "executeConfigurationRules": true },
  "addedNodes": [{ "path": ["<transactionId>", "<parentLineId>"], "addedObject": { "id": "ref_xxx", "businessObjectType": "QuoteLineItem", "Product": "01t...", "Quantity": 1 } }],
  "updatedNodes": [{ "path": ["<transactionId>", "<lineId>"], "updatedAttributes": { "Quantity": 5 } }],
  "deletedNodes": [{ "path": ["<transactionId>", "<lineId>"] }]
}
```

**`transactionContextId` in the response is the session/instance id** — this is what Gate 1's
probe never found on the flow's launch variables (`configuratorContext.contextId` was null in
every capture). It's minted by `configure` itself, not read off launch context. Has a TTL
(documented max 45 min); `configuratorBridge` must re-open with a fresh no-context `configure`
call once expired rather than surfacing an error.

Response shape: `{ catalogProducts, errors, messages, success, transactionContext:
{ SalesTransaction: [{ ...Quote fields, SalesTransactionItem: [...QuoteLineItem tree...] }] },
transactionContextId, transactionContextMappingId, uiTreatments }`. `transactionContext.
SalesTransaction[0].SalesTransactionItem[]` is what `parseInstance()` walks (invariant 5).

**Rule violations confirmed live 2026-08-18 — and `success`/`errors` are NOT the signal.**
Authored a throwaway `ProductConfigurationRule` and violated it; the response came back with
`success: true` and `errors: []` regardless. The actual violation lives in `messages`, keyed by
line/record id, each entry shaped `{ category, message, messageType, primaryRecordId,
relatedRecordId }` (`messageType: "error"` for a blocking-by-convention rule). **`parseInstance()`
must scan `messages` for `messageType: "error"` entries, not check `success`** — checking
`success` alone would silently miss every violation. See `docs/spike-bridge-business-api.md`
for the full live capture. Also confirmed: an `error`-type message does not stop the platform
from persisting the bad value on its own (tested outside the API too, via a plain Quote Line
Item edit) — `configuratorBridge` is what has to hold `applySelection()`'s `accepted` false and
keep the viewer from advancing past a violation; the server won't do that enforcement for it.

**Second failure shape found at Gate 5 — `messages` is not the _only_ signal either.** The
rule-violation case above is `success: true`, `errors: []`, violation in `messages`. A hard/
structural failure (e.g. the `DUPLICATE_ITEM_KEYS_FOUND` bug two entries up) is the mirror
image: `success: false`, `messages: {}` (empty), and the actual error sits in the top-level
`errors` array instead, with `transactionContext` entirely empty. `extractViolations()`
(`configuratorBridge.js`) originally only read `messages`, exactly like this section always
said to — so every hard failure was silently discarded: no violation shown, and worse,
`RcaBridge.normalizeState()` was rebuilding `lastState.lines` from the (empty)
`transactionContext` on every call, wiping a correctly-rendered scene back to blank on every
failed poll tick. That combination is what looked like "clicking does nothing" throughout
Gate 5 testing — the underlying `configure` calls were genuinely failing, just invisibly.
Fixed: `extractViolations()` now reads both `messages` and top-level `errors[]`;
`normalizeState()` now only overwrites `lines`/`totalAmount` when the response actually has
transaction data (`transactionContext.SalesTransaction.length > 0`), otherwise keeps the last
known-good state and only refreshes violations. **Takeaway: always check both `messages` and
`errors` — depending on the failure type, the real signal lives in one or the other, never
reliably in just one.**

`ProductConfigurationRule` is not API-creatable (`createable: false`) — has to be authored via
Setup's Product Configuration Rules Designer, which needs an **active** `RuleLibraryVersion` on
the "Configuration Rules" library first. `RCA_ORG`'s pre-provisioned one
(`Configuration_Rules_v1`) is permanently broken (see Known Traps) — use
`Configuration_Rules_v3` (already active) or its successor.

The underlying Apex namespace is confirmed as `runtime_industries_cpq` (sibling of the flow's
`runtime_industries_cfg`) — both managed, neither retrievable as source. No public `ConnectApi`
Apex wrapper class exists for this feature, so Apex calls it via HTTP self-callout.

**Confirmed live 2026-08-18: the callout must authenticate via Named Credential, not
`UserInfo.getSessionId()`.** A session minted for the interactive Lightning UI (i.e. any call
made from inside the actual configurator flow, not a CLI/API session) is rejected with
`INVALID_SESSION_ID: This session is not valid for use with the REST API` — this restriction
never showed up in `curl` testing because those all used an API-scoped CLI session. The
working setup: an External Client App (`Self_Org_Client`, Client Credentials Flow enabled, Run
As `aadhar@ipt.com`) → External Credential (`Self_Org_API`, OAuth 2.0 / Client Credentials with
Client Secret Flow) → Named Credential (`Self_Org_API`, same org's own domain). Apex's
`ConfiguratorApiService.configure()` calls `callout:Self_Org_API/services/data/v64.0/connect/cpq/configurator/actions/configure`
with no manual `Authorization` header — the Named Credential injects a fresh OAuth token per
call. Full setup trail in `docs/spike-bridge-business-api.md`. **None of this is deployable as
plain metadata** (Consumer Secret / Client Secret are UI-only, encrypted-at-rest) — redoing it
in a fresh org needs the same manual Setup walkthrough.

**Gate 2 build exists and is deployed**: `ConfiguratorApiService.cls` (Apex transport, 100%
covered), `configuratorBridge` (LWC service module — the permanent single seam per invariant 2:
`callConfigure`, payload builders, response extractors), `configuratorBridgeSpike` (throwaway
flow-screen LWC, Gate 1 probe pattern — delete before Gate 5). Confirmed live: option tree
render, add/delete nodes, and rule violations all work correctly in isolation. **Not yet
confirmed live**: native pricing updating in response to our add/delete — blocked by a
pre-existing org bug in the active pricing procedure (see Known Traps), not by the bridge
itself. See `docs/spike-bridge-business-api.md` for the full Gate 2 verdict and everything
ruled out while diagnosing that bug.

The Data Manager LMS-channel question is moot now: `sf org list metadata -m
LightningMessageChannel` already showed no managed channel exists, and direct REST via
`configure` is confirmed working, so **direct calls it is** — no further investigation needed
there.

**Consequence for two-way sync, hit live at Gate 5:** with no push channel, `configuratorBridge`
has no way to learn about a change RCA's _native_ option-group panel makes on its own — it only
knows about state when it makes the call itself. A user clicking in `product3dViewer` correctly
updates both the 3D scene and (once pricing/rules settle) the native panel, since that's one
real transaction underneath; but a change made directly in the native panel does **not**
appear in the 3D scene until `product3dViewer` happens to ask again. Fixed with polling —
`product3dViewer` calls `bridge.getState()` in the background every 4 seconds
(`POLL_INTERVAL_MS`) and re-renders through the same `applyState()` path a click uses, whenever
using `RcaBridge` (skipped for `MockBridge`, which has no external actor to sync with). This
means a native-panel change can take up to one poll interval to show up in the 3D view — not
instant, but no push channel exists to do better.

> **SUPERSEDED 2026-08-22 — the premise of this entire section is wrong.** "Stateless, one add
> per call, multi-select impossible, nothing ever persists" described `configure` used alone
> with a malformed `path`. With the correct payload shape, one `load-instance` context
> accumulates many `add-nodes` calls and `save-instance` persists them all — verified live
> (2 lines → 5 lines → back to 2 via `delete-nodes`). The `ConfiguredLineService` QuoteLineItem-
> DML workaround below solved a problem that does not exist and should be retired. See
> **Gate 5.5 → "Spike RESOLVED 2026-08-22"**.

**SOLVED 2026-08-18 — the Business APIs are stateless _by design_, and the fix is to persist
selections ourselves.** The official docs state it outright: _"These APIs are stateless and
don't recall prior user actions between calls unless state is explicitly persisted and
reloaded."_ So the non-persistence below is documented behaviour, not a licensing defect, and
`transactionContextId` was never the accumulation mechanism — chasing it was the wrong track.

The working pattern, verified end to end live: **write each accepted selection as a real
`QuoteLineItem` (`ConfiguredLineService.addLine` / `removeLine`), then re-read the transaction
through `configure`.** A context-free read returns the saved quote, prices it, and runs
configuration rules across the whole configuration. Live proof: three options persisted through
the service, then one `configure` read returned `success: true`, `errors: []`, **4 items**, and
`TotalAmount = 4896` (2999 + 899 + 599 + 399) with `executePricing: true`. That delivers what
context-chasing never could — real multi-select, persistence across clicks, and working
pricing. `configure` is now used **read-only** by `RcaBridge`; no `addedNodes`/`deletedNodes`
are ever sent, which also sidesteps the org's pricing-procedure bug (it only fires on node
mutation). Persisted lines also carry a real `ProductCode`, so correlation no longer depends on
the Product-Id fallback (kept anyway).

Invariant check: this does **not** weaken invariant 1. `ConfiguredLineService` contains no
eligibility, compatibility or pricing logic — it writes the standard object RCA already reads,
and the bridge immediately re-reads through `configure`, so rendered state, pricing and rule
violations still come from RCA's own response (invariant 5 intact).

Everything below documents the dead end, kept so it isn't re-explored:

**`configure` in this org is effectively single-shot and non-persisting — confirmed by
headless probe 2026-08-18.** Four anonymous-Apex probes against the live endpoint (scripts
pattern: build payload → `ConfiguratorApiService.configure()` → dump `success`/`errors`/item
list) established all of the following, and they collectively cap what Gate 5 can achieve:

| Probe                                                                                                                                                                                                                                    | Result                                                                                                                                                                                                                                 |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Load, no context                                                                                                                                                                                                                         | works, returns DB state                                                                                                                                                                                                                |
| One `addedNodes` entry, fresh context                                                                                                                                                                                                    | works, response includes the new node                                                                                                                                                                                                  |
| **Re-read after that add (fresh context)**                                                                                                                                                                                               | **new node is GONE — nothing was persisted**                                                                                                                                                                                           |
| Reuse a context for a **second mutation**                                                                                                                                                                                                | `DUPLICATE_ITEM_KEYS_FOUND` (with rules on _or_ off — not a rules-engine issue)                                                                                                                                                        |
| Reuse a context for a **read**                                                                                                                                                                                                           | works, repeatable, and shows that context's pending node                                                                                                                                                                               |
| **Two `addedNodes` sharing a parent path**                                                                                                                                                                                               | silently keeps only the **last** one                                                                                                                                                                                                   |
| **Three `addedNodes`, each its own path**                                                                                                                                                                                                | `DUPLICATE_ITEM_KEYS_FOUND`                                                                                                                                                                                                            |
| Reuse a context, 2nd add at its **own** (self) path                                                                                                                                                                                      | `DUPLICATE_ITEM_KEYS_FOUND` — so the failure is **not** path-shape-related; re-tested explicitly because the earlier probes had only ever reused a context while adding at the _same parent_ path                                      |
| `S01_DataManager.userContext.contextId` bound as the context                                                                                                                                                                             | rejected the same way — it is a user-identity context, not the configurator's transaction context. `RcaBridge` accepts it via the `nativeContextId` input and falls back automatically, so binding it is harmless but achieves nothing |
| **The exact payload shape from the official docs** (`path: [txnId, <sourceKey>]`, `addedObject.id = "ref_" + sourceKey`, `SalesTransactionSource = sourceKey` — i.e. all three _different_, unlike our original all-identical `ref_xxx`) | **no change** — single add works, two-in-one-call and context reuse both still `DUPLICATE_ITEM_KEYS_FOUND`. The payload shape was never the cause                                                                                      |
| The same doc-shape test against a **brand-new quote holding only the frame line**                                                                                                                                                        | **no change** — identical failures, so it is not contamination from existing line data either                                                                                                                                          |

`contextResponseType` is v65.0+; the Named Credential path is pinned to v64.0, so sending it
returns `JSON_PARSER_ERROR: Unrecognized field "contextResponseType"`. Bump the endpoint
version first if that field is ever needed.

Note for future probing: `ConfiguratorApiService.configure()` throws `AuraHandledException` on
a non-2xx, and constructing one outside an Aura/VF context raises an **uncatchable**
`System.LimitException` that aborts the whole anonymous-Apex script. Probe scripts must call
`callout:Self_Org_API/...` with a raw `HttpRequest` instead of going through that class.

Consequences, all load-bearing:

1. **One add per call, fresh context every call.** `RcaBridge` now passes
   `transactionContextId: null` on _every_ call including mutations.
2. **Nothing the bridge adds is ever saved.** `save-instance` is licence-gated (403) in this
   org, and `configure` alone doesn't persist — so a bridge-made selection exists only inside
   the response that created it.
3. **Multi-select through the bridge is impossible here.** Each fresh call re-bases on the DB
   state, and batching multiple nodes into one call doesn't work, so a second selection
   necessarily loses the first. A 3-step rack (Capacity/Compute/Power) cannot be assembled via
   `RcaBridge` in `RCA_ORG`.
4. **Polling was removed** (added and retired the same day). It could never see native-panel
   changes (those aren't persisted until Save & Exit either) and it actively wiped the
   viewer's own selection ~4s after each click.

**`ProductCode` is null on lines added via `configure`** — same probe. An added item returns
`{ id: "ref_...", Product: "01t...", ProductCode: null, ProductName: null }`, while
pre-existing persisted lines do carry `ProductCode`. `RcaBridge.toOptionCode()` therefore
correlates on **`Product` (the Product2 Id)** — prefetching the whole option catalog via
`getAddableProductRefs` to build a productId→optionCode map — with `ProductCode` kept only as
a fallback for pre-existing lines. Correlating on `ProductCode` (as `docs/api-contracts.md`
originally guessed) silently failed for exactly the lines the bridge adds, so a selection
could never render as selected even when the add succeeded.

**Net Gate 5 position (superseded 2026-08-22 — see the RESOLVED note earlier in this section):**
`MockBridge` (`Use Offline Mock Bridge = true` on the flow screen) is the working click-to-cycle
demo path and is unaffected by any of this. `RcaBridge` is correct against the API as it
behaved here, but the API's behaviour in this org couldn't support the interaction. Unblocking
it for real needed the `IHeadlessConfiguratorFamily` gate fixed so `load-instance`/`add-nodes`/
`save-instance` (a genuine stateful session) become available — turned out to be a one
Permission Set checkbox fix (`HeadlessConfiguratorUser`), not an Edition/licensing wall as
first assumed. It's fixed now. Gate 6 should build against the real stateful flow rather than
extending `RcaBridge`'s QuoteLineItem-persistence workaround further.

**Reusing `transactionContextId` for a repeated plain load fails live —
`DUPLICATE_ITEM_KEYS_FOUND`.** Found debugging why click-to-cycle appeared to do nothing at
Gate 5: a debug log showed the _first_ `configure` call (no context, opening a session)
succeeding cleanly, and every subsequent call that reused that same `transactionContextId` for
a plain reload — no `addedNodes`/`deletedNodes` at all — failing with
`{"code":"DUPLICATE_ITEM_KEYS_FOUND","message":"...Duplicate Sales Transaction Item key
detected"}` and an empty `transactionContext: {}`. Confirmed by request size alone
(~250-270 bytes, far too small to carry an add-node's Product/PricebookEntry/SellingModel
Ids) that these failing calls were `getState()`-shaped, not add calls — meaning the newly
added background polling was silently failing on its second tick onward, every single time,
and that's what looked like "clicking does nothing." Fix: `RcaBridge.getState()`
(`rcaBridge.js`) never threads a `transactionContextId` at all, even when a mutation context
already exists — always passes `null`, forcing a fresh context-free read every time, which
always returns the transaction's true current state regardless. Only `applySelection()`'s own
add-then-delete sequence keeps a continuous `mutationContextId` thread, kept in a separate
closure variable so an interleaved poll can never clobber or reuse it. Not yet root-caused on
the _platform_ side (why a second reuse specifically fails) — worked around in code, same
posture as the pricing-procedure bug above.

### The metadata model is ONE object again — `Configurator_Asset__mdt`, merged back 2026-09-05

**This reverses the three-way split described below. Do not re-split it.** The split made the model
self-describing at a cost the user felt immediately: adding one product meant creating records
across three objects and keeping their family and option codes in step by hand. The readability it
bought is recovered more cheaply.

|            |                                                                                                            |
| ---------- | ---------------------------------------------------------------------------------------------------------- |
| Object     | `Configurator_Asset__mdt` — 16 fields, **37 records** (was 43 across three types)                          |
| Row kinds  | `Record_Type__c` = **Part** (11) or **Style Rule** (26)                                                    |
| Part       | A piece of the model — the base product (`Is_Frame__c`) or an add-on, **including where it normally sits** |
| Style Rule | What an RCA attribute changes when set to a value: recolour, swap the model, or move it                    |

**What replaces three object names as the explanation, and why it is enough:**

1. **`Record_Type__c` is an EXPLICIT discriminator.** The original single object's real sin was that
   rows were told apart only by which fields happened to be populated. A required picklist fixes
   exactly that, and is readable in a list view.
2. **The page layout groups fields by the ROLE they play** — "2. Part details (Record Type = Part)",
   "3. Style rule trigger (Record Type = Style Rule)", "4. What to show - model, colour, position".
3. **Every field has a description AND inline help text.** The help text is the hover (?) an author
   actually reads; the description is what shows in Setup's field list.

**Normal positions folded INTO the part**, which is why the record count dropped: a part and where
it sits are one thing. `Position__c`/`Rotation__c` on a Part are its normal place; on a Style Rule
they move the target while that value is selected — the same concept in two contexts, which is very
different from the old `Step_Key__c` meaning two unrelated things. `Step_Key__c` (component group,
Part only) and `Target__c` (what a style applies to, Style Rule only) stay separate names; that
separation was the split's one genuinely load-bearing fix and it is kept.

**VERIFIED BYTE-FOR-BYTE.** The emitted viewer config was captured before and diffed after, with
key order normalised: `Sample_Tower` identical; `Sample_Workstation` differs in **six values only**,
all `option.metadataRecordName`, now naming the part record instead of the deleted placement record
— which is correct, since that is where the coordinate now lives. Every coordinate, colour, model,
slot size, step and attribute is unchanged, so `product3dViewer` and `viewer-config.schema.json`
needed no change. 70 Apex tests pass.

**Traps hit building the CMDT layout, all reported one at a time:**

- A **Checkbox field must declare `<defaultValue>`** or the field deploy fails.
- A custom metadata **layout must contain `MasterLabel`, `DeveloperName`, `NamespacePrefix` AND
  `IsProtected`** — each omission is a separate "Layout must contain an item for required layout
  field: <name>" on a separate deploy attempt.
- **`MasterLabel` and `DeveloperName` must have `<behavior>Required</behavior>`**, not `Edit`
  ("Field:MasterLabel must be Required").

The 43 old records and all three objects were deleted explicitly, records first — a deploy never
removes what its payload omits, so a CMDT migration leaves orphans otherwise (see Known Traps).

---

### HISTORICAL — the metadata model was SPLIT IN THREE on 2026-09-04, and merged back on 2026-09-05

One object was serving three unrelated row kinds, told apart only by which fields happened to be
populated. Every row therefore carried the other kinds' fields as permanently-blank columns, and
`Step_Key__c` meant two different things depending on the row. That is now three objects:

| Object                         | Answers                                                                                    | Rows today            |
| ------------------------------ | ------------------------------------------------------------------------------------------ | --------------------- |
| `Configurator_Component__mdt`  | **WHAT parts exist** — the base product (`Is_Frame__c`) and each add-on                    | 11 (2 base + 9 parts) |
| `Configurator_Style_Rule__mdt` | **HOW a part LOOKS** when an RCA attribute is set to a value — recolour, or swap its model | 20                    |
| `Configurator_Placement__mdt`  | **WHERE a part sits** — coordinates and nothing else                                       | 12                    |

**The third object exists at the user's explicit direction and the reasoning should be respected:
coordinates are the one thing authored constantly** (every value is hand-tuned against a model
whose origin sits somewhere different in every file), so they get a dedicated object that drives
no other behaviour — open it, change a number, done. An earlier two-object cut left
`Attach_Offset__c` on _both_ objects with the same API name and two different meanings, which is
exactly the confusion the split was supposed to remove.

`Configurator_Placement__mdt` rows split on one blank-or-not test: a blank `When_Attribute__c` is
the part's **normal** position; a populated one is an **alternative** that applies only while that
attribute value is selected (`When_Value__c`). Six of each today. The six conditional rows were
previously style rules that carried only coordinates — they were never styling anything, so they
became placements and their style-rule records were deleted.

**The emitted JSON is byte-identical, so `product3dViewer` and `viewer-config.schema.json` did not
change.** Style rules and conditional placements are both normalised to a private `StyleEntry`
before assembly, because to the viewer they are the same thing: an entry under
`attributes[id].valueStyles[value]`. A conditional placement always targets the one part it moves.
`option.metadataRecordName` now names the **placement** record when one exists, since its only
consumer is the Arrange panel's help text, whose job is to say where to paste a coordinate.

**Field changes, all of them:**

- Coordinates moved to `Configurator_Placement__mdt` as **`Position__c`** / **`Rotation__c`**.
  `Attach_Offset__c` and `Attach_Rotation__c` are **deleted from both other objects** — a position
  now exists in exactly one place. The Arrange panel's help text names the Placement record and
  those two field names.
- `Step_Key__c` on a style rule is now **`Target__c`** — it never meant "component group" there, it
  meant "which part does this apply to" (`frame`, an option code, or a group name).
- **`Attach_Point__c` and `Variant_Name__c` are GONE.** Both were empty in all 37 records and always
  had been. `attachPoint` was superseded by `Attach_Offset__c` when it turned out no off-the-shelf
  GLB has named anchor nodes; nothing ever authored a variant. The viewer still has dead code paths
  reading `option.attachPoint` / `variantName` — harmless (the keys are simply absent, as they
  already were for every real record), not yet swept.
- `Usdz_Asset_URL__c` survives on the component object only, still unused, kept for S6.3 AR.
- `Mode__c` now lives **only on the base-product record**. Three add-on rows carried a redundant
  copy; Apex only ever read the frame's, so they were not migrated.

**`viewer-config.schema.json` and `product3dViewer` are UNCHANGED.** The emitted JSON is identical,
so the split is invisible outside `ProductConfigProvider`. Verified live after deploy: both families
return the same mode/frame/steps/attributes as before, all six Corner Desk repositioning offsets
intact, an unmapped product still returns a valid empty config.

**`Configurator_Asset__mdt` is DELETED** — object, all 37 records, and every repo file — after the
user confirmed a live Configure session working on the new types. `Schema.getGlobalDescribe()` no
longer contains it. Nothing in the repo references it outside historical notes in this file.

**Found while migrating: the repo had drifted from the org on 8 coordinate values** (monitor, plant,
and all six Corner Desk overrides). The org held the good ones — tuned via the Arrange tool, never
written back to the repo files — so a full `sf project deploy start` would have visibly moved eight
parts. The migration read from the **org**, so the new records carry the correct values. Treat the
org as authoritative for anything the Arrange tool writes, and write it back to source promptly.

### Data model

**Confirmed: the quote line object is `QuoteLineItem`.** RCA-native, standard objects — no
`SBQQ` namespace in the org (the only installed package is OmniStudio). The full RCA quote-line
model is present: `QuoteLineItem`, `QuoteLineItemAttribute`, `QuoteLineRelationship`,
`QuoteLineGroup`, `QuoteLineDetail`. This closes the TDD's open question, the metadata
dictionary's `<QuoteLine>` placeholder, and RAID risk R5.

The three Module 4 custom fields go on `QuoteLineItem`.

### The rack's Product2 catalog data — created at Gate 5, was missing before

**Confirmed live 2026-08-18: `Configurator_Asset__mdt`'s Sample_Tower records (Gate 4) were
metadata-only.** No `Product2` existed with `ProductCode` `FRAME-TWR`/`M-CMP`/`M-PWR`/`M-CAP`
until Gate 5 created them — before that, `X3D_Configurator_Product_Config_Clone` was only
assigned to **Laptop Basic Bundle** (`LB001`) and **Keyboard** (`KB001`) from earlier gate
testing (the picklist-Draft workaround), neither of which is the rack. `product3dViewer` would
have rendered the rack fine (rendering only needs the mdt), but every click-to-select would
have failed cleanly with "can't be added" — `getAddableProductRefs` had nothing to resolve.

Gate 5 created, on the org's existing **Standard Price Book** (`01shg000001aAI1AAM`) and the
existing **"One Time"** `ProductSellingModel` (`0jPhg0000003BlNEAU` — reused, not duplicated,
same one `LB001`/`KB001` already use):

| ProductCode | Name               | List Price |
| ----------- | ------------------ | ---------- |
| `FRAME-TWR` | Rack Frame 42U     | $2,999     |
| `M-CMP`     | Compute Node 1U    | $899       |
| `M-PWR`     | Power Module 2U    | $599       |
| `M-CAP`     | Capacity Module 3U | $399       |

...plus an active `PricebookEntry` and a default `ProductSellingModelOption` for each, and a
new `ProductConfigFlowAssignment` (`AssignmentType = PrimaryConfiguratorFlow`) wiring
`X3D_Configurator_Product_Config_Clone` to `FRAME-TWR` — the frame is what a rep clicks
Configure on; `M-CMP`/`M-PWR`/`M-CAP` don't need their own flow assignment, only to exist as
addable products, since they're added as component lines during that same configuration
session via `configuratorBridge`. The Laptop/Keyboard assignments were left in place
(additive, not a replacement).

**`Product2` + `PricebookEntry` alone is not enough to Add Product from a Quote in this org —
confirmed live 2026-08-18.** RCA's native "Add Products" picker browses a
`ProductCatalog` → `ProductCategory` → `ProductCategoryProduct` hierarchy, not the Pricebook
directly; a product with no `ProductCategoryProduct` link simply never appears in that search,
Pricebook membership notwithstanding. `Laptop Basic Bundle`/`Keyboard` already sat under the
existing **Hardware Catalog** (`0ZShg0000004EKYGA2`, categories `Laptops`/`Desktops`/
`Accessories`, all top-level, no parent). Gate 5 added a new top-level category, **Servers &
Racks**, under that same catalog, and linked all four rack products into it via
`ProductCategoryProduct` (only `ProductCategoryId` + `ProductId` are settable on that
junction — `Name`/`CatalogId`/`ProductToCategory` are system-computed, not createable). Any
future product added to this org needs the same two-step treatment:
`Product2`+`PricebookEntry`+`ProductSellingModelOption` makes it _sellable_;
`ProductCategoryProduct` makes it _findable_ in the native Add Products UI. The two are
independent — missing either one fails silently (no error, the product just doesn't show up
in search) rather than with a clear message, so if a newly created product isn't showing up
in Add Products, check catalog category membership before assuming something else is wrong.

**A third, independent setting: `Product2.ConfigureDuringSale` — confirmed live 2026-08-18.**
Even sellable and findable, `FRAME-TWR` had no **Configure** row action on the Quote Line
until this picklist was set. It was blank on all four rack products; `Keyboard`/
`Laptop Basic Bundle` (both already working) have it `Allowed`. Fixed: `FRAME-TWR` set to
`Allowed` (it's the root product a rep clicks Configure on); `M-CMP`/`M-PWR`/`M-CAP` set to
`NotAllowed` (they're added as component lines during that session, not configured
themselves — matching how Laptop Basic Bundle's own non-configurable add-on, "Laptop Bag",
is explicitly `NotAllowed` rather than left blank). So a product needs all **three**
independent things before Configure will work end to end: `PricebookEntry` +
`ProductSellingModelOption` (sellable), `ProductCategoryProduct` (findable in Add Products),
and `ConfigureDuringSale = 'Allowed'` (shows the Configure action at all). All three fail
silently/separately — missing any one looks like a different symptom (not found in search vs.
found but no Configure action vs. Configure present but add-node fails), which is why they
took three separate rounds to fully diagnose. Any future product added to this org for
configurator testing needs all three, not just the two already documented above.

### Documented platform limits to respect

Max configuration nesting depth (~5 levels), max nodes per API call, and session expiry.
Check "Product Configuration Limits" in Salesforce Help before designing anything recursive.

---

## The demo product

**Primary: a 42U configurable network / server rack.**

Chosen deliberately, not arbitrarily:

- Exercises **slot mode** natively — a frame with capacity, components consuming 1U/2U/4U,
  stacking bottom-up. This is exactly what `Is_Frame__c` + `Slot_Size__c` model.
- Geometry is boxes. Low-poly GLBs are authorable in an hour and load instantly. No
  licensing risk, no artist dependency, no 40MB file problem.
- Constraint rules write themselves and demo beautifully: total U capacity, power budget,
  "UPS must occupy the bottom slots", "redundant PSU requires the 2U chassis".
- Credible across manufacturing, telco, healthcare, and IT services — one demo, many verticals.

Sample option set (author as metadata, never as code):

| Step    | Options                                     | Slot size    |
| ------- | ------------------------------------------- | ------------ |
| Frame   | 42U rack, 24U rack                          | frame record |
| Compute | 1U server, 2U server, 4U GPU chassis        | 1 / 2 / 4    |
| Network | 24-port switch, 48-port switch, patch panel | 1            |
| Power   | 1500VA UPS, 3000VA UPS, PDU                 | 2 / 3 / 1    |
| Cooling | Fan tray, blanking panel                    | 1            |

**Secondary: a modular equipment cart.** Exercises **attach mode** (named anchor points:
top surface, side rail, base) and — critically — proves the TDD's acceptance criterion that
a second product line onboards with _metadata only, no code_. Build this second, and build
it without touching Apex or JS. If you have to touch code, the metadata model is wrong.

If the rack is swapped for something else, it should be a one-line change in
`data/demo/` seed metadata and nothing else.

**Naming reconciliation with the backlog.** Tasks T1.1.3 and T1.3.1 name the sample families
`Sample_Tower` (slot: `FRAME-TWR`, `M-CAP`, `M-CMP`, `M-PWR`) and `Sample_Workstation`
(attach). These are the same two products described above — the rack _is_ the tower, the cart
_is_ the workstation. Use the backlog's `Product_Family__c` values verbatim so the metadata
matches the build specs; the rack/cart wording here is just the demo narrative.

---

## Repo layout

```
force-app/main/default/
  lwc/
    product3dViewer/          # the viewer — product-agnostic, config-JSON driven
    configuratorBridge/       # LWC service module — ONLY RCA-coupled code
    showroom/                 # guest-facing showroom page
    showroomLinkAction/       # rep-facing "Create Showroom" quick action panel
    signaturePad/             # draw / upload / paste a signature
  classes/
    ProductConfigProvider.cls           # mdt -> viewer-config JSON
    ConfigurationSnapshotService.cls    # PNG -> ContentVersion on quote line
    ShowroomLinkGenerator.cls           # mint / list / revoke / delete links
    ShowroomController.cls              # guest-safe read + passcode + signing
    ShowroomOtpService.cls              # passcode crypto, delivery, verification
    ShowroomSignatureService.cls        # turns an acceptance into records
    ShowroomTestData.cls                # @IsTest factory shared by the test classes
  objects/
    Configurator_Asset__mdt/            # THE metadata model — Parts and Style Rules, one object
    Showroom_Token__c/                  # one expiring token per generated link
  layouts/
    Configurator_Asset__mdt-...         # sections + help text ARE the model's documentation
  quickActions/
    Quote.Create_Showroom               # the rep entry point (add it to the Quote layout)
  triggers/
    OrderItemConfiguration.trigger      # copies config fields quote line -> order product
  staticresources/
    threejs/                  # bundled three.js + GLTFLoader + OrbitControls
    demoWs* / demoFrameTwr*   # demo GLBs, one static resource per model
  flows/                      # cloned Product Configurator flow
docs/
  3D-Configurator-Handbook.docx         # THE deliverable reference — architecture, the
                                        # product-onboarding procedure, and the operations
                                        # runbook, in three parts. Written to stand alone.
                                        # Regenerate: docs/guide-source/build_doc.py,
                                        # which then runs finalize-docx.ps1 (Word COM) to fill
                                        # the TOC, so the file opens with no "update fields?"
                                        # prompt (2026-09-14 - the prompt, and a borderless
                                        # cover table, were user-reported). Without Word it
                                        # falls back to update-on-open.
  Mosaic-Demo-Guide.docx                # for whoever presents the demo: pre-demo checklist,
                                        # 16-step script (do / say / point at) with real
                                        # screenshots, feature inventory, prospect Q&A,
                                        # troubleshooting. Screenshots in docs/demo-guide/
                                        # screenshots/ (numbered, cropped). Regenerate:
                                        # docs/guide-source/build_demo_guide.py
                                        # (imports the Doc helper from build_doc.py)
  Product-Handoff-Spec.docx             # what a supplier must send us to build a product
                                        # line: models, CSVs, prices, plus an LLM prompt.
                                        # Written for US. Regenerate:
                                        # scripts/tools/make-handoff-doc.mjs
  Client-Onboarding-Handbook.docx       # the same questions asked of a PAYING CLIENT, in
                                        # their language. Audience is a functional/ops
                                        # manager who knows products, prices and rules and
                                        # nothing about Revenue Cloud; sections 7 and 8 tear
                                        # off for their design team and their SF admin.
                                        # Regenerate: scripts/tools/make-client-handbook.mjs
  client-intake/                        # the fill-in worksheets that handbook refers to.
                                        # Headers only, deliberately - an example row in a
                                        # template comes back as if it were real data.
  RCA-3D-Configurator-Technical-Design.docx   # original TDD — historical input, predates
                                              # every architecture finding in this file
  RCA-3D-Configurator-Diagrams.html
  RCA-3D-Configurator-Backlog.xlsx      # incl. the Metadata Dictionary tab
  API GUIDE.docx                        # Salesforce's official Configurator API guide. This
                                        # is what corrected the `path` shape at Gate 5.5 and
                                        # unblocked the whole stateful flow - keep it.
  ACSE.pptx                             # the Avalo ACSE sales configuration sheet, source of
                                        # truth for that family's options and rules
  org-recon.md                          # Gate 0 findings
  spike-extension-point.md              # S0.1 deliverable — done, see Gate 1
  viewer-config.schema.json   # done — drafted at Gate 3, implemented at Gate 4
  api-contracts.md            # written at Gate 5
lib/threejs-r128/             # three.js r128 UMD + GLTFLoader + OrbitControls.
                              # NOT deployed. Raw material for the `threejs`
                              # static resource built in Gate 3 / S2.1.
data/demo/                    # per-product seed scripts (org data the package cannot carry)
scripts/tools/                # model generators, placement verifiers, document generators
                              # (project-doc/ holds the Handbook and Demo Guide builders)
```

**Root tidied 2026-09-14:** the stock DX template leftovers (`manifest/package.xml`,
`scripts/apex/hello.apex`, `scripts/soql/account.soql`, the template `README.md`) and a
one-off probe (`scripts/apex/print-viewer-config.apex`) are deleted; `README.md` is now a real
one-page orientation pointing at the docs and `CLAUDE.md`. `scripts/reset-demo.sh` never existed

- "reset" is the `data/demo/*` scripts plus the RCA_DEV_ED teardown recipe recorded under Packaging.

A car-configurator prototype that predated this plan was removed on 2026-08-18 — it hardcoded
product data (violating invariant 3) and targeted Lightning pages, not `lightning__FlowScreen`.
Its only durable output was the verified three.js r128 bundle, preserved in `lib/`.

As of Gate 4 (2026-08-18), `force-app` actually contains: `classes/ConfiguratorApiService.cls`
(+ test, 100% covered), `remoteSiteSettings/Self_Org_API.remoteSite-meta.xml` (currently
unused now that the Named Credential exists — harmless, not yet removed),
`lwc/configuratorBridge/` (the permanent seam), `lwc/configuratorBridgeSpike/` (throwaway,
delete before Gate 5 same as the Gate 1 probe), `staticresources/threejs` (three.js r128 UMD +
GLTFLoader + OrbitControls, zipped from `lib/threejs-r128/` — **not** throwaway, Gate 5 reuses
it as-is), `settings/` (retrieved `ProductConfigurator`/`RevenueManagement` settings, reference
only), `objects/Configurator_Asset__mdt/` (all 11 fields per the Metadata Dictionary),
`customMetadata/Configurator_Asset.Sample_Tower_*` (4 records — 1 frame + 3 options, family
`Sample_Tower` — `M-CAP` deliberately has no `Model_Asset_URL__c`, proving the missing-asset
fallback), `classes/ProductConfigProvider.cls` (+ test, 100% covered — see `docs/viewer-config.schema.json`),
and `staticresources/demoFrameTwrGlb` / `demoMCmpGlb` / `demoMPwrGlb` (real per-option demo
GLBs, generated via `scripts/tools/generate-box-glb.mjs`, superseding Gate 3's throwaway
`demoBoxGlb` — now deleted from the org). `lwc/threeJsViewerSpike/` was going to be deleted
at Gate 5 per the usual spike-cleanup convention, but the user asked to keep it live in
`RCA_ORG` as a standing demo of the rendering stack — it now points at `demoFrameTwrGlb`
instead of the retired `demoBoxGlb`. (Hit a real Custom Metadata XML namespace trap authoring
the records above — see "Known traps".)

As of Gate 5 (2026-08-18, code-complete): `lwc/product3dViewer/` now exists (`product3dViewer.js`

- `.html` + `.css` + `viewerModel.js` — the pure, three.js-free parseInstance/nextOptionInStep/
  computeSlotStack logic, kept separate so it's unit-testable without a WebGL context).
  `lwc/configuratorBridge/` grew to its final Conventions-specified interface: `mockBridge.js`
  and `rcaBridge.js` implement `getState()`/`applySelection()`/`onExternalChange()`, and
  `configuratorBridge.js` (the barrel — the single seam stays at `c/configuratorBridge` as a
  whole, not one file inside it) adds `createBridge()`/`createMockBridge()`/`createRcaBridge()`
  on top of its existing Gate 2 transport primitives. `classes/ProductConfigProvider.cls` grew
  one method, `getAddableProductRefs()` — a generic `ProductCode` → {Product2, PricebookEntry,
  ProductSellingModel} Id resolver, needed because `Configurator_Asset__mdt` deliberately has no
  Product Id field (see `docs/api-contracts.md`). `docs/api-contracts.md` itself now exists
  (was the one remaining missing-contract-file item). Real `Product2` catalog data for the rack
  was created directly in `RCA_ORG` (not as deployable metadata — see "The rack's Product2
  catalog data" above); it is data, not source, so nothing under `force-app` represents it.
  `lwc/configuratorBridgeSpike/` was still present at the time of writing; it has since been deleted
  (Gate 5.5), as has `threeJsViewerSpike` (2026-09-05, with its Lightning App Page and tab). **No
  spike components remain in the org or the repo.**

---

## Conventions

- Apex is `with sharing` by default. Guest-path exceptions must be explicitly commented
  with the reason.
- Apex coverage **≥85%** on packageable classes. Jest tests for every LWC.
- Naming: mdt fields end `__c` inside `Configurator_Asset__mdt`; Apex services are
  `<Noun>Service`; LWC files camelCase.
- `configuratorBridge` ships **two implementations**: `MockBridge` (offline/local demo, no
  org dependency) and `RcaBridge` (real Business API calls). Same interface:
  `getState()`, `applySelection(stepKey, code, selected)`, `onExternalChange(cb)`.
  `applySelection` resolves to `{ accepted, violations, state }`.
  **MockBridge is a first-class deliverable** — it lets the viewer be developed and demoed
  without an RCA org and without network flakiness on stage.
- Disable all interactive controls while an API call is in flight (`isApiInProgress`).
  Concurrent mutations corrupt the instance state.
- Debounce quantity changes.
- Never `console.log` in committed code; use a `LOG_LEVEL` guard.

### Code style - set 2026-09-07, and Prettier enforces most of it

- **180-character lines.** `printWidth: 180` is in `.prettierrc`, so `npm run prettier` is the arbiter and the
  pre-commit hook keeps it that way. Do not hand-wrap something that fits: if a call, a SOQL query or a
  signature is under 180 characters it goes on one line. The only lines that legitimately exceed it are
  string literals Prettier cannot break, and single-line XML `<description>` / `<inlineHelpText>` values,
  whose content is what an admin reads in Setup and must not be re-wrapped.
- **Every Apex class, trigger and LWC `.js` file opens with exactly two lines**: `// Developed by Aadhar Agarwal`
  then `// <one-line description of what the file does>`. Set by the user 2026-12-05; no multi-line headers.
- **Every comment is ONE line and describes what the code does**, never what it used to do. No multi-line doc
  blocks, no history ("fixed", "tried", "confirmed live on <date>") - that belongs in this file only.
- **Metadata `<description>` and `<inlineHelpText>` are one sentence each** - objects, fields, flow, tabs,
  permission sets, static resources, LWC meta and LWC property descriptions. No paragraphs.
- **No comments in `.xml` metadata files at all.** Field descriptions and help text are metadata, not
  comments, and stay.
- **Use a normal hyphen `-`, never an em dash.** Applies to code, comments, strings, everything.

The 2026-09-07 pass applied all of this across `classes/`, `triggers/` and `lwc/`: 17,215 source lines to
14,032, with 504 em dashes and 11 XML comments removed. It also fixed two real defects it surfaced - a doc
comment in `ProductConfigProvider` and another in `ShowroomLinkGenerator` had drifted above the wrong method,
so each was documenting its neighbour.

A second pass on 2026-09-13 joined 73 two-line comments that fit in 180 characters (Prettier does not re-wrap
comments, so this needs a script - a throwaway one, not kept) across 9 files, trimmed the pin-to-viewport
comments in `product3dViewer.js` to behaviour only, and re-verified: no XML comments, no trailing whitespace,
no double blank lines, no em dashes, no TODO-style comments. The only lines over 180 are string literals in
`ConfiguratorSetupService` (setup instructions) and one error message in the viewer.

A third pass on 2026-12-05 (pre-GitHub cleanup) applied the two-line header and one-line-comment rule to every
file, cut all metadata descriptions to one sentence, and verified the change was comment-only by comparing
comment-free ASTs (JS) and token streams (Apex) against a backup: zero code changes. Jest 81/81, Apex 134/134
in `RCA_ORG` after deploy. Same day: the three leftover spike LWCs (`configuratorLmsProbe`,
`configuratorBridgeSpike`, `configuratorContextProbe`) were deleted from the org, the 11 retired
Sample_Tower/Sample_Workstation products were set `IsActive = false`, 35 `Avalo_Medical` CMDT records in
`product-data/` were refreshed from the org (it held Arrange-tool positions the repo lacked), and the
`Showroom_Token__c` tab and `All` list view were retrieved into source.

**2026-12-06 - ONE PRODUCT LEFT, and the repo is a git repo.** At the user's direction every product except the
Medical Cart was deleted from `RCA_ORG`: 36 Product2 (rack, workstation, probes, all of `Avalo_Medical`) with their
groups, components, attributes (22 + 18 picklists + 91 values), classifications, prices, flow assignments, two
categories and two quote lines on the old "SM Test Quote"; then the 182 `Avalo_Medical` CMDT records and 63 `avalo*`
static resources by destructive deploy. Zero failures; Medical Cart verified intact afterwards. `product-data/`,
`data/demo/avalo-medical/`, the pre-Rodin carts and one-off scripts were MOVED (not deleted) to
`..\IPT_Revenue_Project_Backup_2026-12-05\` - `org-data\*.json` there holds FIELDS(ALL) of every deleted record, so
anything can be re-inserted. Org-only metadata (Quote/QLI/OrderItem layouts, three Quote flexipages, two extra
permission sets, the External Client App + OAuth settings, the Experience site bundle/Network/CustomSite, and the old
`reference/settings`) now lives in `force-app/` with everything else - the user rejected a separate folder as
needless complexity. `reference/` is gone. **Consequence for a future package build:** the External Client App,
`settings/`, the Experience site and the standard-object layouts cannot go in a package, so they must be moved out
or `.forceignore`d at that time. Git remote (from 2026-12-10): https://github.com/aadharLPT/mosaic.git, branch `main`. `.gitignore` is an
allowlist: force-app, config, lib, build files, CLAUDE.md, README.md, the guides, handbooks, `docs/guide-source` and `scripts/demo`.
HANDOVER.md, data/, the other docs and `scripts/tools` stay local.

---

## Build order — do not skip ahead

Current phase: **PHASE 1 IS COMPLETE, 2026-09-04 — configure -> quote line -> quote PDF carrying
the 3D drawing, all confirmed live.** Gate 6 (quote line) done bar its tests: S4.1 + S4.2 + S4.3.
Gate 7 (document generation) done by a route the earlier recon did not anticipate — **NOT** RCA
Document Generation, which was found to blank image tokens, but the org's existing classic Quote
Template plus a rich-text field (`Quote.Saved_Configuration__c`) holding an `<img>`. Nothing of
RCA's doc-gen pipeline had to be stood up. Gate 8 (Virtual Showroom, renamed from "Deal Room")
jumped ahead of it and S6.1 + S6.2 are confirmed working end to end — a guest opens a link with no
login and sees the configured product in 3D with its priced components.

**GATE 8 IS NOW ALL BUT DONE — updated 2026-09-05.** S6.5 (passcode), S7.2 (revocation) and S6.4
(e-signature) were all built and verified live; the customer journey runs configure -> quote line ->
quote PDF -> showroom link -> passcode -> sign -> quote Accepted with the signature filed against
it. See the Gate 8 section for each, and read the Known Traps on guest-context Apex before touching
anything the guest user runs.

**Genuinely open, in priority order:**

1. **Tests — Apex classes now DONE (2026-09-05), Jest still outstanding.**
   `ConfigurationSnapshotServiceTest` (new, 3%→88%), `ShowroomSignatureServiceTest` (new, 35%→95%)
   and `OrderItemConfigurationTest` (new, 0%→100%) close the three gaps this file used to list.
   Together with the pre-existing `ShowroomOtpServiceTest`, `ShowroomLinkGeneratorTest`,
   `ShowroomControllerTest`, `ProductConfigProviderTest` and the shared `ShowroomTestData` factory —
   **132 Apex tests, all green.** Attribute-driven JSON (`QuoteLineItemAttribute` rows) is
   deliberately untested in all of these, same reason `ProductConfigProviderTest` already gives:
   `AttributeDefinition`/`AttributePicklistValue` are not insertable in a unit test. One real
   constraint hit and worth keeping in mind for any future test in this org:
   **`QuoteLineItem.ParentQuoteLineItemId` is `createable=false, updateable=false`** (confirmed by
   `getDescribe()` — note an earlier version of this entry claimed a live probe had proven it, but
   that probe only showed the field is null when nothing sets it, which proves nothing; the
   describe is the actual evidence). Nobody can write it — not tests, not Apex, not the REST API;
   RCA populates it itself via the `QuoteLineRelationship` node. So
   `ShowroomTestData.persistedLines()`'s three lines are real and persisted but FLAT, not a
   hierarchy, and SKU/payload tests against it correctly assert a root-only SKU (`TEST-BUNDLE`),
   not a bundle-plus-components one. Bundle STRUCTURE is only testable via
   `ShowroomTestData.inMemoryBundle()`'s JSON-deserialize trick, which is why
   `ShowroomControllerTest` uses that instead.
   **KNOWN TEST GAP this creates, which the coverage % actively hides:** `buildSku`'s join and
   `buildPayload`'s components array are only ever exercised with an EMPTY component list. The
   loops run zero times, so they count as covered while the behaviour that produces the real
   `WS-DESK+WS-CHR+WS-DRW+…` value is verified by nothing. Closing it needs a `@TestVisible`
   component seam on `ConfigurationSnapshotService` (the way `ShowroomController.linesForTest`
   already does it), since `describeConfiguration` reaches components by SOQL and in-memory
   records cannot reach it otherwise.
   An `OrderItem` carrying `QuoteLineItemId` also requires its `Order.QuoteId` to point at that
   line's own Quote, or the insert fails `FIELD_INTEGRITY_EXCEPTION` — plain referential integrity,
   a non-issue in production (RCA's quote-to-order conversion sets both) and a trap only for
   hand-built records. **Jest: 81/81 green as of 2026-09-14** (5 suites; the note that "no Jest
   exists" was stale). The two hotspot-pill tests that had failed for days were not a viewer bug:
   the test's fake `MeshStandardMaterial` had no `userData`, so `makeSeeThrough` threw on the first
   selected part and no scene was built. A three.js fake needs `userData = {}` on materials.
2. **S6.3 AR** — needs a USDZ per model for iOS Quick Look; Android already works off the GLBs.
3. **The Gate 5.5 MockBridge attribute item** — the offline demo path, which Conventions require
   stay first-class.
4. **Coverage — RESOLVED 2026-09-09. 156 Apex tests, 100% pass, and the number that matters is
   84.3%, not the org-wide figure.** Package version creation measures the Apex _in the package_,
   so the stock Experience Cloud controllers (`LightningLoginFormController` 45%,
   `LightningForgotPasswordController` 50%, and friends) are **not** a packaging blocker — they are
   not in `force-app`. Measured separately: **package classes 1321/1567 = 84.3%**, non-package
   stock controllers 216/291 = 74.2%, org-wide 75%. Do not chase the org-wide number again.

   What actually closed the gap was two classes with **no test class at all**, both invisible in a
   coverage report because Salesforce omits classes with no coverage rows — an absent class reads
   like a passing one, so scan for missing names, not for low percentages:

   | Class                      | Before              | After   |
   | -------------------------- | ------------------- | ------- |
   | `ConfiguratorSetupService` | none (new that day) | **87%** |
   | `QuoteDocumentController`  | none                | **64%** |

   `QuoteDocumentController` needed the same `@TestVisible linesForTest` seam `ShowroomController`
   already has, for the same documented reason: `ParentQuoteLineItemId` is writeable by nobody, so a
   bundle hierarchy cannot exist in a test. **The seam substitutes only the structure query** -
   `build.items` still comes from `ConfigurationSnapshotService.currentPayload`, which reads the
   database, so an in-memory root correctly yields zero rows. Covering the payload path needs the
   root's Id to be a **real persisted line** while the hierarchy around it comes from the seam;
   that combination is what `testGetConfiguredBuilds_RealRootLine_PrintsItsPayloadRows` does.
   Still uncovered there: the family-styling and attribute-pairing branches, which need real
   `Configurator_Asset__mdt` style rules matching the test products.

   Also fixed: `ProductConfigProviderTest` asserted **unversioned** `/resource/<name>` URLs in five
   places, left behind by the 2026-09-07 versioned-static-resource change. Those assertions could
   only pass in an org where the resource was missing, so they had been passing for the wrong
   reason. Replaced with an `assertResourceUrl` helper that checks the `/resource/` prefix and the
   `/<name>` suffix, which holds whether or not a version segment is present.

**Manual steps waiting on a human:** add the **Create Showroom** quick action and the **Files**
related list to the Quote page layout; **republish the Experience site** after any LWC change;
quote-template cosmetics (Setup-only, see Gate 7).

**What changed on 2026-09-05:** the metadata model was merged back to ONE object
(`Configurator_Asset__mdt` — see its section, and do not re-split it); the quick action was renamed
to `Quote.Create_Showroom` / "Create Showroom"; and the `showroomLinkAction` panel was redesigned
(Copy inside the link card, the acceptance shown above the create form rather than below it, the
re-acceptance warning tinting the whole form instead of nesting a box inside a box, status dots on
the link list). The redesign was **visual only** — no behaviour changed.

**Where 2026-08-23 left it.** A full day of UI and architecture work on top of Gate 5.5, all
confirmed live by the user. Read these sections before touching the viewer:

- **Hotspot pills** replaced clicking bare geometry — labelled, colour-coded, projected each frame.
  The canvas is no longer a selection surface at all.
- **One flow serves every product** — the family is resolved from `S01_DataManager.rootProductId`,
  not a literal. Adding a product needs no flow clone.
- **`Sample_Workstation`** exists: a second product, attach mode, real CC0 models. This closes the
  backlog's S1.3 intent, though **not** strictly "metadata only, no code" — it required
  `Attach_Offset__c` and the code to consume it, because no off-the-shelf model has named anchors.
  The NEXT product genuinely is metadata-only.
- **`docs/add-a-3d-product.html`** was the step-by-step onboarding runbook written from that build.
  **DELETED 2026-09-08**, superseded by `docs/3D-Configurator-Handbook.docx` Part 2, which covers
  the same ground against the current single-object metadata model.
- Selection is tracked **per option, not per step**; `S01_Header` was removed from the flow; the
  viewer owns its own header.

Not done: Gate 5.5's outstanding MockBridge item, and the attach offsets on the workstation are
first estimates that may want visual tuning. Neither blocks Gate 6.

**Working end to end in `RCA_ORG` as of 2026-08-22**, confirmed by clicking through real
Configure sessions:

- `product3dViewer` renders inside the native configurator flow alongside RCA's own Attributes
  Panel and Option Groups, showing only the 3D canvas (plus errors and rule violations).
- Clicking an empty slot **selects**; clicking a placed cube **deselects**. RCA's checkboxes
  follow, both directions, via the configurator message channel. **Both launch paths** —
  Configure on a saved quote line, and Configure straight from Browse Catalog.
- Ticking/unticking in RCA's panel re-renders the model.
- Changing a picklist attribute in RCA's panel recolours the model, from metadata.
- Saved attributes and components are restored correctly on reopen, scoped to the configured
  bundle line.
- **Save & Exit is clean** — the "entity is deleted" failure is gone.

The viewer's panel is the canvas alone, centred in the column the flow gives it (the column's
width is set by the flow layout and cannot be narrowed from the component), with the camera fit
to the model's bounding box on first render — `frameCamera()`, run **once**, since re-framing on
every rebuild would snap the camera back and discard the user's orbit.

### Prior art reference — attribute UI patterns worth matching

A public demo video from an unrelated Salesforce consultancy (not a client of ours — a
third-party "accelerator" pitch, conceptually similar to this project) showed a more polished
version of this same idea. Two things from it are worth deliberately matching, captured here so
the reference doesn't need re-explaining:

1. **Two distinct UI patterns for two distinct RCA data models**, not one uniform checkbox
   list: single-value **picklist dropdowns** (their examples: Color, Battery Pack, Safety
   Package, Payload Capacity, Operating Environment) driving true RCA **Product Attributes**
   (`QuoteLineItemAttribute`/`AttributePicklistValue` — a value stored on the root line itself),
   alongside **checkboxes** for actual addable/removable component products (their examples:
   LiDAR Navigation, Vision Sensor — same model as our rack's Compute/Network/Power/Cooling).
   Toggling a picklist attribute visibly changed the 3D model (color swap, a structural change
   like wheels-vs-legs on an "Operating Environment" toggle) exactly the way our option
   selection already does.
2. Labeled hotspot callouts on the 3D model, an explicit "Save Snapshot" action, and a
   rotate/auto-rotate toggle — cheap client-side polish, no RCA coupling, worth folding in
   opportunistically once Gate 5.5/6 stabilize (not urgent, not blocking).

**Decision made 2026-08-22: go for full parity, not the cheaper single-select-option-group
shortcut.** Attribute-type steps must be real RCA Product Attributes, not just a "pick only one
option" UI constraint layered on the existing add/remove-a-product-line mechanism.

**The prior-art demo's pills DECODED 2026-08-23 — they are COMPONENTS, not attributes.** Screen
captures of that video were compared frame to frame against our build. Its floating pills map
1:1 onto the checkbox list beside the model and onto the option-group tabs below it (LiDAR
Navigation / Vision Sensor -> a NAVIGATION group and a Navigation tab; Docking Station /
Fast-Charge Cell -> POWER; the two RoboArm items -> ATTACHMENTS) — i.e. the same
`ProductComponentGroup` structure our Capacity/Compute/Power tabs render. **Green = selected,
blue = available**, holding across all twelve pill/checkbox pairs in two frames with no
exception. So a pill click is precisely the `isSelected` channel publish the viewer already
performs; nothing new is required against RCA. Its _attributes_ are the dropdowns above
(Color / Battery Pack / Safety Package / Payload Capacity / Operating Environment), changed only
in the panel — and they drive **structural** variants, not just colour (Operating Environment
swaps a tracked chassis for spider legs), which `Model_Asset_URL__c` / `Variant_Name__c` already
support with no code change, only unauthored records.

Its quote lines after Save & Exit show the bundle parent at **USD 0.00** with the base unit
itself as a priced component beneath it — a pure-container bundle. Ours puts $2,999 on the frame
instead. Cosmetic; the nesting structure is already identical to what we produce.

**BUILT 2026-08-23 — hotspot pills, and the selection-model bug finding them exposed.**

- **Selection is now tracked per OPTION, not per step** (`parseInstance`, `computeSlotStack`,
  `MockBridge`). An RCA component group may allow several components at once (the reference's
  ATTACHMENTS group has both ticked); keying selection by step key collapsed every group to
  single-select and would have silently dropped the second of two lines RCA had accepted. It
  went unnoticed only because every group on the demo rack holds exactly one option. Placements
  now carry `optionCode`, and a group with several selected options stacks all of them.
- **Pills are plain DOM over the canvas**, not three.js sprites — crisp text, real button
  clicks, keyboard/screen-reader support for free. `rebuildHotspots()` creates them per rebuild;
  `updateHotspotPositions()` projects each anchor to canvas pixels every frame inside
  `animate()`, wrapped so a throw drops the labels instead of freezing the scene.
- **No new metadata field was needed.** The anchor is the mesh already placed for that option
  (slot placement, or the attach-point node), so pills work in both modes with zero authoring.
  Add anchor-offset fields only if pills ever need nudging off the geometry.
- **A pill click is a toggle; the bare cube/ghost click still cycles.** Deliberate: a pill names
  one component, but cycling is the only way to reach options 2..n of a multi-option group from
  the model.
- Pill labels come from the mdt record's `MasterLabel`, now emitted as `option.label`
  (`ProductConfigProvider`, `docs/viewer-config.schema.json`), falling back to the option code —
  a readable name never becomes a literal in JS (invariant 3). The three rack records were
  relabelled to match their `Product2` names (`Capacity Module 3U` etc.). Verified live.
- Canvas enlarged to 460x400 in a `.viewer-stage` wrapper, which is the positioning context the
  pill layer needs.

**Pills confirmed working live 2026-08-23** in a real Configure session. Three follow-ups applied
the same day, at the user's direction after comparing against the reference video:

1. **The canvas is no longer a selection surface.** The pointerdown/pointerup handlers,
   `raycastStepKey`, `cycleStep`, `publishStepChange`, `applyStepChange` and
   `nextOptionInStep` are all **deleted** — clicking the geometry used to toggle whatever was
   behind the cursor, which fired on clicks aimed near a pill. Selection now happens only on a
   pill or a checkbox, each of which names exactly one component. Dragging to orbit is all the
   canvas does. (Consequence: options 2..n of a multi-option group are reachable from the
   checkbox list, not from the model — the cycle that used to reach them is gone.)
2. **Ghost wireframe cubes removed.** An unselected option now gets `buildAnchor()` — an empty
   `THREE.Group` with no geometry or material — purely so its pill has a world position to
   track. Matches the reference, where an unselected component simply is not drawn. The frame's
   own black edge outline is **kept**: the frame is 18% opaque and would otherwise be invisible
   on the white background.
3. **A component-group checkbox panel now renders beside the canvas**, grouped and labelled by
   `Step_Key__c` (the ProductComponentGroup), mirroring the reference's NAVIGATION / POWER /
   ATTACHMENTS / BASE sections. A checkbox routes through the same `toggleOption` ->
   `publishOptionChange` path a pill does, and is snapped back to RCA's last reported value
   before publishing so the browser's own toggle never becomes an optimistic update.

**TRIED AND REVERTED 2026-08-23 — the reference's right-hand checkboxes as category-grouped
Checkbox ATTRIBUTES. Don't rebuild this without new evidence.** The user read those pills as
toggling attributes, not components, and the schema supports it: `AttributeCategory` /
`AttributeCategoryAttribute` exist, and **`ProductClassificationAttr` has both an
`AttributeCategoryId` and a `DisplayType` of `CheckBox`**. It also explains the one thing the
component reading could not — their quote showed **2 line items** with five things ticked,
which is exactly what you get if most of those checkboxes are attributes that never reach the
quote.

Built it live on `FRAME-TWR`: three categories (Capacity/Compute/Power), three `Checkbox`
`AttributeDefinition`s, wired through `ProductClassificationAttr` (with `AttributeCategoryId`
set and `DisplayType = 'CheckBox'`) and `ProductAttributeDefinition`. **The panel did not group
them.** All nine attributes rendered flat under the single "Other" tab, interleaved
alphabetically — "Capacity Module 3U" next to "Chassis Color". RCA renders attribute categories
as _tabs_, and the new categories produced none. Reverted in full (all four object levels plus
the categories); `FRAME-TWR` is back to its six Gate 5.5 attributes.

Two reasons not to chase it: the checkboxes are **cosmetic** — an attribute value on the bundle
line, no quote line and no pricing, so the working component path is strictly better — and it
put two different things on screen both named "Capacity Module 3U". If it is ever retried, the
untested lead is the **`AttributeCategoryAttribute` junction**, which was never populated (only
`ProductClassificationAttr.AttributeCategoryId` was); the panel may group by that instead.

**LAYOUT 2026-08-23 — the real difference from the reference was panel placement, not data
model.** Reference: right column = Attributes Panel, bottom = Option Groups. Ours had Column1
(width 7) holding viewer + attributes + option groups stacked, and Column2 (width 5) holding
only the Summary. `S01_AttributesPanel`'s `<fields>` block was moved from Column1 into Column2
above `S01_Summary`, by editing the flow XML directly and deploying (flow **version 21**,
Active). Column1 is now viewer + option groups; Column2 is attributes + summary.

**LAYOUT AGAIN 2026-09-13 — the viewer is PINNED and lives in Column2 now; the option groups have
Column1 to themselves.** Prospect feedback via the lead: on a 14" MacBook the rep scrolled up and
down constantly between the component list and the model, because both sat in one column of one
scrolling modal. Three changes, all deployed to `RCA_ORG` and synced to the managed copy:

1. Flow: `x3DProductConfiguratorViewer` moved to Column2, columns **6/6** (were 7/5). **The user
   then re-laid it out in Flow Builder and the org copy was retrieved into both project folders
   (2026-09-13)**: Column1 = transaction header, breadcrumbs, `S01_AttributesPanel`,
   `S01_OptionGroups`, `S01_Summary`; Column2 = the viewer **alone**, so the pinned panel shares
   its column with nothing and every native panel scrolls on the left.
2. `product3dViewer` **pins itself to the viewport** while the page scrolls past it
   (`pinToViewport()`). **CSS `position: sticky` cannot work here** — every flow-runtime wrapper
   around the component is exactly as tall as the component, so sticky has no room to stick. The
   panel body (`.viewer-pin__body`) goes `position: fixed` once its natural position scrolls above
   where it sat at scroll zero, and the placeholder (`.viewer-pin`) keeps the height. **The first
   build tried to identify the scroll container from a capturing `scroll` listener and did nothing
   live** — synthetic shadow retargets `event.target` and patches `contains()` to refuse across
   shadow trees, so the "is this our scroller" check always failed. The rewrite looks for no
   scroller at all: `pinToViewport()` runs **every frame from `animate()`**, records the highest
   `top` the placeholder has ever had (its natural position, since it is the first thing in its
   column), and **keeps the body fixed at that line from the first frame, at scroll zero included**
   — pinning only once the placeholder had moved painted one frame with the panel scrolled before
   script caught it, a flicker at the top of every scroll the user noticed immediately. At scroll
   zero fixed and in-flow coincide, so always-fixed costs nothing. Four builds before that, each
   corrected by a user screenshot: (2) `position: fixed` landed ~100px right and up — **the modal
   sits under a transformed ancestor, so fixed coordinates are relative to the modal, not the
   window**; (3) `translateY` re-applied per frame was positionally right but **visibly dragged** —
   the compositor scrolls first and script catches up a frame later, so the panel slid and snapped
   back on every wheel tick; and the max-tracked `pinTop` went stale on browser zoom. Current:
   `position: fixed` (compositor-stable) with the ancestor offset **measured** — place, read where
   it landed, fold the difference into `pinOffset`, converges in one frame — and the natural
   position computed exactly as `rect.top + scroller.scrollTop`, where `findScroller()` walks up
   from the host through synthetic shadow roots (`parentNode`, then `.host`) to the first
   `overflow: auto|scroll` ancestor that actually overflows, then via `document.elementsFromPoint`.
   **BOTH RETURN NOTHING IN THE LIVE FLOW — confirmed by console (`pin scroller via point: none`)
   — so the max-tracking fallback is what actually pins in `RCA_ORG`.** Kept the lookups because
   they cost nothing and may work under native shadow elsewhere, but do not build on them. A third
   candidate is the capturing `scroll` event's `event.target`, accepted on **geometry only** (spans
   the panel horizontally and is taller than it) since `contains()` is unusable — untested whether
   it ever lands here. **The fallback's remembered top IS reset on `resize`** (browser zoom fires
   it): the value is CSS px and a centred modal's top margin changes with zoom, so a value from 50%
   is wrong at 90% — the user saw a fast 50→90 leave it "scrolled above". The reset waits out
   `PIN_RESIZE_QUIET_MS` first because reflow frames report positions that are not real. Cost,
   stated to the user: a zoom while scrolled down unpins until one scroll back to the top.
   Skipped when `readOnly` — the showroom is a different page and was not tested.
   **2026-09-14: the configurator's MESSAGE BAR covers the pinned panel when a warning appears.**
   `S01_Messages` (with `areMessagesFixed`) expands at the top of the scroll area, and the panel,
   fixed at its remembered line, ended up under it with no way to scroll it out. Fixed by probing:
   `measureCover()` runs 4x a second while pinned, puts the body at its uncovered position, then
   walks `document.elementsFromPoint` down from the panel's top-left in `PIN_COVER_STEP` steps until
   the topmost element at that point belongs to the panel again (our own Arrange panel does not
   count as cover); that distance is `pinCoverOffset`, added to the pinned top and subtracted from
   the fit room. `elementsFromPoint` IS usable here (it returns the full hit-test stack including
   foreign elements) - it was only useless for finding the scroller because nothing in the stack
   reports overflow. Known cosmetic leftover: if the bar expands while at scroll zero, the fallback
   raises `pinTop`, and when the bar later collapses the panel stays that much lower than natural
   until a resize resets it. Accepted.
3. **The canvas yields height rather than the pin refusing.** Two layers: CSS
   `clamp(220px, calc(100vh - 490px), 420px)` on `.viewer-stage_fit` (added only when not
   `readOnly`) for the unpinned size, and at pin time `pinToViewport()` **measures** the room
   between the panel's home and the footer and shrinks the stage inline to fit, floor
   `PIN_MIN_STAGE_HEIGHT` (220). The placeholder keeps the unshrunk height so the column below does
   not move. This replaced a constant: "490px of chrome" was right up to 110% zoom and wrong at
   120%, where the modal header wraps to two lines and the chrome grows. Ctrl-plus had been
   unpinning because the fit guard correctly refused a panel that would cover Save & Exit.

**CONFIRMED WORKING LIVE by the user, 2026-09-13**, across a zoom ladder 50% → 120% and back:
the model holds still on the right while the component list scrolls on the left. **Shipped as
managed 1.1.0.1, released the same evening** (see the managed-package table). Two packaging facts
from that build: after a released version, the next one must carry `ancestorVersion: "HIGHEST"`
in `sfdx-project.json` or it is not an upgrade path (the CLI shows `Ancestor Version` filled once
it is right), and the version number was bumped to `1.1.0.NEXT` since the change is a real
feature over 1.0.0. Native levers checked in the docs: **Compact Mode** is Salesforce's own answer to this exact complaint (Spring '25 notes:
_"the product configurator required a lot of scrolling"_) and is just the header toggle; nothing
native pins a component. `S01_OptionGroups` also has `showInlineAttributes` /
`numberOfInlineAttributes` (currently false / 5) — inline attributes on the tiles would save the
drill-down but make the list longer, so left off.

### Sample_Workstation — the second product, attach mode, real 3D models (2026-08-23)

Proves the multi-bundle path end to end and replaces generated boxes with real art. Built
**without a single flow change** — the first product to benefit from dynamic family resolution.

**Assets: Kenney Furniture Kit, CC0.** Public-domain dedication, free for commercial use,
attribution optional — safe for a prospect-facing asset that may be packaged for AgentExchange.
Source: <https://kenney.nl/assets/furniture-kit>. Six parts, 3-39 KB each (limit is 5 MB):
`demoWsDesk`, `demoWsMonitor`, `demoWsKeyboard`, `demoWsChair`, `demoWsLamp`, `demoWsDrawers`.
The Car Kit (<https://kenney.nl/assets/car-kit>, also CC0) was rejected — 50 models, but they are
whole vehicles plus crash debris, not bolt-on parts.

**CRITICAL FINDING — no off-the-shelf model has named anchor nodes.** Inspecting the GLBs' glTF
JSON showed node names like `desk(Clone)`, `drawer` — nothing resembling `MONITOR_MOUNT`. Named
empties must be authored deliberately in a 3D tool, so attach mode's original
`frameObject.getObjectByName(attachPoint)` could never work with a downloaded asset. **New field
`Attach_Offset__c`** ("x,y,z", parsed in Apex to a typed `attachOffset`) places an option by
coordinates in the frame's own space. `attachPoint` still wins when it resolves; the offset is the
fallback that makes ANY model usable unedited. This is the single change that makes "find a model
online and use it" viable.

Also fixed: the frame is rendered see-through **only in slot mode** now. That treatment exists so
rack modules inside the frame stay visible; a real product model at 18% opacity just looks broken.

**New org traps, each a hard DML failure:**

- `AttributePicklist` **and** `AttributePicklistValue` both require `Code`. The error names only
  the field — `Required fields are missing: [Code]: [Code]` — never the object.
- `AttributePicklistValue.Code` is unique **ORG-WIDE**, not per picklist. An unprefixed
  `ARCTIC_WHITE` collided with the rack's Chassis Color value of the same name. Prefix by family.
- `ProductRelatedComponent.ProductRelationshipTypeId` is **required and not defaulted** — use the
  standard `Bundle to Bundle Component Relationship` type, which the rack's rows also use.
- `ProductConfigurationFlow`'s flow API name lives in **`FlowIdentifier`**; there is no
  `FlowApiName`. `ProductComponentGroup` sizes are `MinBundleComponents`/`MaxBundleComponents`,
  not Min/MaxQuantity.
- Anonymous Apex **rolls back entirely** on an uncaught exception, so a partially-failed setup
  script leaves nothing behind — re-run freely.
- **ONLY THE BUNDLE PARENT MAY CARRY THE CLASSIFICATION THAT HOLDS THE ATTRIBUTES.** Found
  2026-08-23 from the Summary panel showing the desk's attribute values on the _LED Desk Lamp_
  line. Attributes are associated at the **`ProductClassification`** level
  (`ProductClassificationAttr`), and RCA instantiates every one of them as a
  `QuoteLineItemAttribute` on **every quote line whose product is based on that classification** —
  `ProductAttributeDefinition` (the product-level row) does not gate this. The workstation setup
  script set `Product2.BasedOnId = 'Configurable Workstations'` on all seven products, so each of
  the six component lines got its own frozen copy of all six attributes. The rack was accidentally
  correct: only `FRAME-TWR` has a classification, `M-CAP`/`M-CMP`/`M-PWR` have `BasedOnId` blank.
  **Diagnostic:** the copies freeze the _defaults_ at add time and never update, so a component
  line showing values that differ from the parent's is this bug, not two sources of truth.
  Fixed by clearing `BasedOnId` on the six components (it **is** `updateable` and `nillable`,
  unlike `Product2.Type`) and deleting the 36 duplicate rows. **Any future bundle: give the
  classification to the parent only.**
- Two SOQL restrictions on these objects, both easy to mistake for a syntax error:
  `QuoteLineItemAttribute` rejects relationship filters/ordering entirely (_"operation is not yet
  supported by this sObject storage type"_) — gather line Ids first, then query by Id; and
  `QuoteLineItem` rejects `ParentQuoteLineItemId` in a WHERE unless `QuoteId` is also filtered,
  as a **single-value** predicate (`IN :ids` fails the same way as omitting it), so loop per quote.
  Deleting `QuoteLineItemAttribute` needs `Database.deleteImmediate`, matching `insertImmediate`.

Structure: bundle `WS-DESK` (Workstation Desk 1600, $1200) with groups Display / **Accessories
(max 2 — deliberately multi-select)** / Seating / Storage, over `WS-MON` $450, `WS-KBD` $95,
`WS-LAMP` $120, `WS-CHR` $680, `WS-DRW` $340. One `DESK_FINISH` picklist attribute (Natural Oak /
Arctic White / Graphite) repainting the desk. Setup script pattern is the rack's, verbatim.

Verified live from the Product2 Id alone: family `Sample_Workstation`, mode `attach`, all five
options with resolved assets and parsed offsets, all three finish values with picklist Ids, and
the ProductRelatedComponent -> option-code map.

**ATTACH-MODE BUGS FOUND ON FIRST LIVE RUN, 2026-08-23 — all three were attach-mode only, which
is why the rack never showed them.**

1. **Deselected parts stayed on screen.** `rebuildScene` empties `contentGroup`, but attach-mode
   options are added as children of the FRAME, and the frame is a single shared instance handed
   back by `assetCache` on every rebuild — so it carried its old children into the new scene and
   a part could be added but never removed. Slot mode adds options to `contentGroup` directly and
   was unaffected. Fixed with `purgeAttachedOptions()`, which strips any descendant carrying a
   `userData.optionCode` before placement. **Anything cached and reused across rebuilds has to be
   cleaned, not just detached from the group being cleared.**
2. **The second option of a group had no pill at all.** Placement showed selected options, or one
   placeholder per empty group — so `Accessories` rendered only the Keyboard and the LED Desk Lamp
   was unreachable from the model until something else caused it to render. Slot mode needs that
   one-placeholder rule (unselected options of a group would pile into one slot); attach mode does
   not, because every option has its own authored position. Attach mode now anchors **every**
   option.
3. **The camera framed the desk alone.** `Box3.setFromObject` measures geometry only, and an
   unselected option is an empty anchor node contributing none — so a configuration that opens
   empty zoomed tight to the frame and everything added later fell outside the view.
   `frameCamera()` now folds in every anchor's world position, which is stable from the first
   render (see 2) and so still runs exactly once. `CAMERA_FIT_MARGIN` raised 1.15 -> 1.35, since
   an anchor is a point but the model that appears there has real size.

**Intermittent "Can't clear X from the model here" — FIXED 2026-08-23, and the fix is a targeted
wait, NOT a lock.** A deselect must name the quote line it removes. RCA mints that id on select
and **never publishes it**, so it is unknown until the Data Manager republishes its line list a
moment later; deselecting inside that window failed to build a payload and the viewer refused
(correctly — a missing or stale key hangs the Data Manager). `awaitDeselectChange()` now retries
building it, 150ms x 8.

**A whole-component publish lock was tried and REVERTED the same day. Don't reintroduce it.**
It was added on the theory that concurrent clicks caused the one-off
`Cannot invoke "java.lang.CharSequence.length()" because "this.text" is null` modal — a guess,
never verified. It made every click wait on RCA's confirmation, which the user rightly rejected
as sluggish and unlike the reference demo. **A select carries only a ProductRelatedComponent
reference and nothing that can go stale, so selects need no serialisation at all**; only a
deselect is order-sensitive, and that is handled where the risk is. The likelier cause of that
NPE was the attach-mode geometry leak (item 1 above): the scene showed parts RCA did not have
selected, so clicking one published a deselect for a line that never existed — a stale id, which
is exactly what RCA answers with that NPE. Fixing the leak should remove the cause; if the modal
returns, investigate the id being published, not click concurrency.

**AN ATTRIBUTE CAN NOW CHOOSE A COMPONENT'S MODEL — 2026-08-23.** Two independent controls over
one component, which is the pattern most real configurators need: the **pill selects or clears**
the component, and a **picklist attribute decides which model that selection renders**. Demonstrated
by `WS-POT` (Desk Plant) with `WS_PLANTER_STYLE` -> Round / Tapered / Trough, three CC0 plant
models from the same Kenney kit. The pill never cycles variants — that was explicitly rejected.

Two gaps had to close first, both small:

- **Attach mode ignored `attributeAssetFor` entirely.** The override was wired into the frame and
  into slot-mode options only, so the mode the workstation actually uses could never swap a model.
- **Targeting was per GROUP.** `Step_Key__c` doubles as the styling target and held only a group
  name or `frame`, so an override meant for the plant would also have replaced the keyboard and
  lamp sharing its group. **The target now accepts an OPTION CODE**, resolved most-specific-first:
  option code -> group -> untargeted catch-all. `targetScopeOf` became `targetScopesOf` and the
  colour path uses the same resolution, so both kinds of styling target identically.

`targetScopesOf` still stops at the first owning node. That matters in attach mode, where options
are children OF the frame: continuing up would make every frame-targeted style apply to the parts
sitting on it.

Group caps are real and easy to forget: `ProductComponentGroup.MaxBundleComponents` had to go 2 ->
3 before a third Accessories component could be selected alongside the other two.

**MODEL ORIGINS ARE NOT CONSISTENT — compute offsets from min/max, never from size.** The plant
first rendered hanging off the desk. Cause: within the SAME Kenney kit, the desk's origin sits at a
corner (`min -0.01, 0, -0.38`) while the plant's is CENTRED in x/z (`min -0.095 … max 0.095`).
Placing the plant at `x = 0` therefore put half its geometry past the desk's left edge. An
`Attach_Offset__c` positions the model's ORIGIN, so the authored value has to account for where
that origin sits inside the geometry — which only `inspect-glb.mjs`'s min/max tells you. Size alone
is not enough and will look like a placement bug every time. The one thing that was consistent:
every part has `min.y = 0`, so resting something on a surface is just that surface's height.
Deliberately not auto-centred in code — that would misplace every corner-origin model instead.

**Still manual before it will configure:** Setup -> Decision Tables ->
`Price_Book_Entry_Decision_Table_v2` -> **Refresh** (every new product needs this), then add the
desk to a quote and hit Configure. Attach offsets are first estimates from the GLB bounding
boxes and will want visual tuning — each is one metadata value.

**ONE FLOW SERVES EVERY PRODUCT — 2026-08-23. `S01_DataManager.rootProductId` is the key, and it
was available all along.** The flow used to bind `productFamily` as the literal string
`Sample_Tower`, which meant a fresh flow clone per configurable product. Flows are the least
maintainable artefact here (the managed template is unretrievable; a clone has to be recovered
from an obsolete version via the Tooling API when anything is lost), so that does not scale.

The Data Manager publishes **`rootProductId`** — the `Product2` Id of the bundle being configured
— and RCA's own `S01_ConfigHeader` consumes it. Nothing else needed to exist. Note
`configuratorContext` is _not_ a source for this: `productId` is confirmed absent from that Apex
type, and `parentName` is the **Quote** name, not the product (see `docs/spike-extension-point.md`).

Wiring now (flow **version 23**, Active; no `Sample_Tower` literal remains anywhere in the flow):

```
rootProductId → S01_DataManager.rootProductId   (was: productFamily → "Sample_Tower")
```

`ProductConfigProvider.getViewerConfigForProduct(productId)` resolves
`Product2.ProductCode` → the frame record whose `Option_Code__c` matches → that record's
`Product_Family__c` → the family's config. **No new field and no product→family mapping table**:
the metadata model already requires frame `Option_Code__c` to equal the product's `ProductCode`,
since that is how a response line is correlated back to an option.

Verified live: `getViewerConfigForProduct(<FRAME-TWR Id>)` returns family `Sample_Tower`, name
`Rack Frame 42U`, mode `slot`, 3 steps. An **unmapped** product (`KB001`) returns
`productFamily: null`, `frame: null` and its real name — the viewer then names the product and
says to author a frame record, rather than throwing.

Adding a 3D-configurable product is therefore: create the RCA bundle, author metadata records,
add one `ProductConfigFlowAssignment` row. **No flow clone, no code, no new LWC.** The assignment
can target a `ProductClassification` rather than a single product, so a family of similar bundles
needs one row between them.

**Since 2026-09-05 "author metadata records" means ONE object, `Configurator_Asset__mdt`:** invent a
`Product_Family__c`, add one Part row per piece (the bundle itself with **Is Base Product** ticked,
then each add-on, each carrying its own `Position__c`), and a Style Rule row for anything an
attribute should change. That is the whole job — no keeping option codes in step across three
objects. The record's page layout and per-field help text explain which fields belong to which row
kind, so an author does not need this file open to do it.

`productFamily` survives as an explicit override for hosts with no Data Manager — the offline
MockBridge demo, and any non-flow host. Inside the flow, binding it is now the wrong choice.

**Timing:** `rootProductId` is empty on first render like every Data Manager output, so
`renderedCallback` **waits** for it rather than initialising with null (which would have locked
the viewer into "no metadata" for the life of the screen — the same trap that made
`configuratorContext.contextId` and `contextMetadata` look permanently absent). A 10s timeout
turns "never arrived" into a specific message instead of a blank panel.

**HEADER BAR + AUTO-ROTATE + ATTRIBUTE-DRIVEN MODEL SWAP, 2026-08-23.** Three pieces of
reference parity, all deployed:

- **The reference's header row is its own component's, not RCA's** — product name left, attribute
  values and Rotate/Save Snapshot right, one row inside their card. Ours matches it, and
  **`S01_Header` was REMOVED from the cloned flow** (version 22) so the name appears once. Nothing
  in the flow referenced its outputs, so removal was clean. **This deliberately gives up the
  configurator's Quantity box** — the user's call: quantity is editable on the quote line after
  Save & Exit. `S01_Header` is the _product_ header only; `S01_ConfigHeader` (page title, Product
  Validation / Instant Pricing / Compact Mode toggles) is a different component and stays.
  The title is `productName` from `configure`'s `catalogProducts[0].name` (`extractProductName`),
  falling back to `frame.label` from metadata on the Browse Catalog path where no catalog is
  returned. Both come from the org — no product name is ever a literal in the LWC (invariant 3).
- **The attribute values render as chips, not running text**, and the header is white while the
  canvas sits on a faint tint (`#fafaf9` / `SCENE_BACKGROUND`) so the model area reads as the
  panel's content. **The canvas colour lives in JS, not CSS** — three.js paints it — so
  `SCENE_BACKGROUND` and `.viewer-container`'s background have to be changed together.
- **The viewer fills its column now.** It was a fixed 460px canvas centred in whitespace, which
  read as unfinished beside RCA's full-width panels. It is now one bordered panel — toolbar
  strip over a 100%-width, 420px-tall canvas. The renderer follows the width automatically via
  the `ResizeObserver` already watching the container.
- **Auto-rotate** is `OrbitControls.autoRotate`, which needs nothing but the `update()` the
  damping already calls each frame. Starts on, button toggles to "Rotate"/"Stop Rotation". Purely
  local — it never touches the bridge or the channel.
- **The attribute summary strip** renders values only, resolved through `values[]` because a
  picklist arrives as a `0v6…` Id and would otherwise print raw.
- **REVERTED 2026-08-23, same day: an attribute must not REPLACE the frame's geometry.** Wired
  `MOUNTING_STYLE` to swap the frame model and it looked broken live — the frame turned
  horizontal while the slot-stacked modules stayed vertical, because `computeSlotStack` stacks
  bottom-up on a fixed axis regardless of the frame's shape. Both records are back to colour-only
  (`Step_Key__c = Power`, `Color_Hex__c` set, no asset). `demoFrameTwrWallGlb` is left deployed
  but unreferenced.
  **The user's real requirement is ATTACH, not swap** — "if the product is a radio and the
  attribute is antenna, an antenna gets attached to the model". That is additive geometry at a
  named anchor, which is what **attach mode** (`Attach_Point__c`, `placeAttachOptions`) already
  does for options — it has simply never been driven by an _attribute_. Whoever builds this
  should extend attach mode to attribute values, not revive the swap.
- **The swap plumbing survives but nothing uses it.** `attributeAssetFor(target)`
  resolves an `assetUrl` style for `'frame'` or a step key, and `rebuildScene`/`placeSlotOptions`
  prefer it over the authored default. `MOUNTING_STYLE` demonstrates it: Rack-Mount →
  `demoFrameTwrGlb` (tall), Wall-Mount → `demoFrameTwrWallGlb` (wide/shallow, generated by
  `scripts/tools/generate-box-glb.mjs`). Both records retarget `Step_Key__c` to `frame` and drop
  `Color_Hex__c`, so they never fight `CHASSIS_COLOR` over the frame's colour — colour and
  geometry are separate style keys on the same target.
  A colour change still repaints in place; only a change that adds _or removes_ an asset override
  triggers a full rebuild (`renderedWithAssetOverride`), since clearing one has to rebuild just as
  much as setting one.
- Fixed while doing it: `addEdgeOutline` re-outlined the same mesh on every rebuild, because
  `assetCache` shares loaded GLB objects across rebuilds and the existing guard only skipped the
  outline `LineSegments`, not the already-outlined mesh. Latent before; model-swapping makes
  rebuilds frequent enough to matter. `mesh.userData.hasEdgeOutline` now marks it.

`StaticResource.Description` is capped at **255 characters** — a longer one fails the deploy.

**This supersedes the "viewer is the 3D surface ONLY" rule in the ARCHITECTURE entry below.**
That rule was written believing a second option selector on screen was what caused "entity is
deleted". It was not — writing through the **Business API** while the native Data Manager held
its own session was. Views are free; owners are not. The viewer now has three views of option
state (pills, checkboxes, RCA's own panels) and one owner, because every change it makes goes out
on `lightning__productConfigurator_notification` and it never writes to the database.

### Avalo_ACSE — the first REAL customer product, onboarded 2026-09-05

A prospect's actual product line, supplied by the user's lead as a zip (22 schematic GLBs +
`manifest.csv` + the generator script) plus a 2-slide sales configuration sheet (`docs/ACSE.pptx`).
Built end to end in `RCA_ORG`: 22 static resources, 28 `Configurator_Asset__mdt` records,
22 `Product2` records in a real bundle, 3 RCA attributes, 6 component groups.

The supplied zip itself was deleted 2026-09-08 once every file in it was verified present in the
repo: the GLBs as `data/demo/avalo-acse/original-assets/*.original.glb`, the manifest as
`data/demo/avalo-acse/source-manifest.csv`, and the supplier's own generator, which existed
nowhere else, extracted to `data/demo/avalo-acse/original-assets/generate_acse_glb.py`. That
script is the origin of the `+Y up, metres, origin at the base/mounting face` convention.

**INVARIANT 4 EXCEPTION, DELIBERATE AND FLAGGED.** "No client names anywhere" was written for the
reusable core, which gets shown to competing prospects; it did not anticipate onboarding a real
customer product. The brand appears only in _data_ — metadata record names, static resource
names, `Product_Family__c = 'Avalo_ACSE'`, and org records. **No Apex or JS changed**, so the
accelerator itself is still clean. Excluding this family from a packaged build is deleting one
set of metadata records + static resources, nothing else. Do not let a future product follow this
into code.

**What the drop contained, and what it did not.** Sufficient: geometry, dimensions, part codes for
the six catalogued items, option grouping, attach sides, and one genuine business rule. Missing and
supplied by us: **all prices** (placeholders — see `SPEC` in the setup script), positions for the
eight parts whose manifest rows were `0,0,0`, and manufacturer part numbers for the eleven
accessories the sheet names but does not number (`IV-POLE`, `O2-HOLDER`, … are our codes).

**The asset set is the cleanest this project has had** — one deliberate origin convention
(`+Y up, metres, origin at the base/mounting face`), verified part by part with `inspect-glb.mjs`
rather than trusted. Unlike the Kenney furniture, no per-model origin surprises.

**Two geometry conventions, not one**, which is what the `Rotation__c` values encode:

- side accessories put their mounting face at `x=0` and extend **+X**, so a left-panel part needs
  `0,180,0` to extend outward;
- bins and tilt-front units extend **+Z**, so a back-face mount is also `0,180,0`.

**Layout was authored, not supplied — the manifest's own positions collide.** Eight parts had no
position at all and the rest overlapped (extension shelf through laptop tray, A&E bracket through
IV pole, and the NARC dividers buried inside a solid drawer block). `scripts/tools/verify-acse-placement.mjs`
applies `placeAt()`'s exact maths to the real GLB bounds and fails on any interpenetrating pair;
it reads the deployed metadata, so it cannot drift from what the org renders. Current state: 21
parts, all flush against a cart face, **zero interpenetration**.

**Where the real rules came from.** The sheet's _"A&E Bracket is also included in the BOM – Specify
Left or Right"_ is modelled as a `[1..1]` component group, defaulting **right** because the sheet's
tie-break is "default left if there is no handle on the left" and this cart's handle is on the left.
The six divider colours (Blush Salmon / Cantaloupe / Extreme Yellow / Horizon Blue / Lavender /
Pure Lime) are a real picklist attribute that recolours the drawer inserts.

**A SIZE VARIANT IS AN ATTRIBUTE, NOT A SIBLING COMPONENT — corrected 2026-09-06, and this is
the modelling rule to apply to every future product.** Small/Medium/Large storage bin,
4/5/6-bin tilt unit and 2/3-tier shelf shipped as nine separate `Product2` records in three
component groups. The user caught it immediately: _"there is only one option to add storage bin
and then from attribute panel i can choose which one i want"_. They were right. These are not
different components, they are one component in three sizes, and **the tell is that all the
variants render in the same place** — because there is only one place. They are now three
products (`ACSE-BIN`, `ACSE-TILT`, `ACSE-SHELF`), each with a picklist attribute
(`ACSE_BIN_SIZE`, `ACSE_TILT_BIN_COUNT`, `ACSE_SHELF_TIERS`) whose values swap the model — the
`WS_PLANTER_STYLE` pattern, targeting the **option code** so a group-mate is never also restyled.

Two consequences worth knowing before doing this again:

- **`MaxBundleComponents = 1` is not enforced.** RCA's panel prints _"Select up to 1 product"_
  and still lets a rep tick all three, which is how the stacked-in-one-place rendering was
  reached. Do not rely on a max-1 group to keep co-located alternatives apart — collapse them
  into an attribute instead, which makes the exclusivity structural.
- **Collapsing N products into one loses N-1 part numbers and N-1 prices.** Part numbers are
  preserved by putting them in the picklist VALUE (`Large (12082)`), so the choice still reaches
  the quote line as a `QuoteLineItemAttribute` and lands in `Configuration_Payload__c`. **Price
  is the real loss**: one product carries one `PricebookEntry`, so the size deltas
  (22/26/34, 145/165/185, 155/195) collapse to the default variant's price. Recovering them
  needs RCA attribute-based pricing — `IsPriceImpacting` on the attribute plus the
  `Attribute_Based_Adjustment_Decision_Table` this org already has — which is real pricing
  configuration, not a metadata edit. Not done; flagged to the user.

**NOT every group of alternatives is a size variant.** Drawer inserts were deliberately left as
two components: the spec sheet shows a Standard NARC kit **and** several Half kits in the same
cart, so they are genuinely independent and an attribute would remove the ability to have both.
The test is whether a real configuration can contain two of them at once, not whether they look
similar in a list.

**Two options that share a mounting position MUST be mutually exclusive in RCA.** The verifier
caught 2-tier and 3-tier accessory shelves interpenetrating. The first fix was a `[0..1]` group;
that turned out not to be enforced (above), which is why they became an attribute instead.
Staggering the tilt units in height to "make them all visible" was also tried and is wrong: it
invents a physical arrangement the product does not have.

**A CustomMetadata DeveloperName is case-insensitive-unique, and so is a Windows filename.**
A new style rule slugged `Shelf_2T` silently occupied the same file as the retired part record
`SHELF_2T`, so the generator wrote it and the cleanup step then deleted it — the variant simply
vanished, with no error, and was caught only because the placement verifier printed one fewer
part than expected. Slug variants distinctly (`Shelf_Tiers_2`), and treat a record that quietly
fails to appear as a name collision before anything else.

**A colour attribute repaints the WHOLE target object** (`applyAttributeStyling` traverses every
mesh). That is right for the monochrome divider trays and would be wrong for the cart body, which
is crème panels + charcoal drawers + steel. So the cart's bumper/lock options are non-visual RCA
attributes with no style rule — deliberately, not an omission.

**Still manual before it will configure:** Setup → Decision Tables → `Price_Book_Entry_Decision_Table_v2`
→ **Refresh**. Confirmed still required — `configure` returns
_"We couldn't retrieve the product and price information"_ until it is run.

#### The cart body has a COLOUR attribute now — 2026-09-07, and it needed no code

"I can't change the colour of the cart" was accurate: the family's only colour rules were the six
divider-kit colours targeting the drawer inserts. The cart body had none, and the note recording
that decision explains why — a colour rule used to repaint the WHOLE target, which is right for a
monochrome divider tray and would have turned a creme-panel/charcoal-drawer/steel-caster cart one
flat colour.

**`Target_Node__c` removed that constraint, so the omission is no longer justified.** The supplied
base cart's meshes are named exactly right for it, so this was one attribute plus eight metadata
records and **zero code**:

| Scheme                                    | `Target_Node__c`                               | Matches   |
| ----------------------------------------- | ---------------------------------------------- | --------- |
| Solid ("Extreme Blue")                    | `end_panel_*\|bumper\|drawer_pull_*\|handle_*` | 15 meshes |
| Accents ("Light Creme with Blue Accents") | `bumper\|drawer_pull_*`                        | 11 meshes |

`worktop`, `drawer_stack`, `base_plate`, `keyless_lock_rail` and the casters are deliberately
excluded — laminate, charcoal and steel on every variant.

`data/demo/avalo-acse/10-cart-colour.apex` creates `ACSE_CART_COLOR`;
`build-cart-colour-rules.mjs` emits the rules and **fails the build if a pattern matches no mesh in
the real GLB**. That guard is the point: a `Target_Node__c` that matches nothing fails SILENTLY,
leaving a colour picklist on screen that does nothing — indistinguishable from the bug being fixed.

**`DeveloperName` is capped at 40 characters too, not just `MasterLabel`.** A 44-character name
failed with _"Value too long for field: fullName maximum length is:40"_ and rolled back all 258
records in the deploy. Both limits are now asserted in the generator.

**A pipe reads as `&#124;` in a debug log.** The stored value is a literal `|`; the log renderer
escapes it (so do the `|` separators in your own `System.debug` string). Check with
`String.contains('|')` before believing the metadata is corrupted.

#### The push handle is a COMPONENT now, and the supplied cart was Z-FIGHTING — both 2026-09-07

`scripts/tools/rebuild-acse-cart.mjs` rewrites the supplied base cart. It always rebuilds from
`data/demo/avalo-acse/original-assets/acseBaseCart.original.glb` — the pristine file, kept OUTSIDE
`staticresources` so it is never deployed as a second cart — so re-running is safe and reversible.

**1. The handle was baked in.** `handle_post` / `handle_grip` were meshes inside the cart, so every
cart had one and no rep could pick a side. They are removed from the scene and re-emitted as
`acseHandleLeft` / `acseHandleRight`, wired up by `11-handles.apex` as a `[0..2]` **Handles** group
— which expresses None / Left / Right / Both structurally, so "both" needs no special case and each
handle reaches the quote as its own priced line. Part records come from `build-handle-parts.mjs`,
which recomputes the position from the model's own bounds so metadata and geometry cannot drift.

**2. THE "FLICKER" WAS Z-FIGHTING, AND IT WAS IN THE MODEL, NOT THE VIEWER.** `base_plate`
(y 0.1397–0.1778) and `worktop` (y 1.0922–1.1176) are full-width slabs spanning x ±0.3048, and the
end panels spanned the SAME x over y 0.1397–1.1176 — so each slab passed straight **through** both
panels, with front, back and outer faces exactly coincident over the shared volume. Two surfaces at
identical depth make the renderer choose arbitrarily per pixel per frame, which is the shimmer.

Fixed by trimming the panels to sit BETWEEN the slabs (a node `scale`+`translation`, so **no vertex
data is touched**). The silhouette is unchanged because the slabs are full width and already cover
the trimmed ends — and it is more correct under paint, since the worktop is laminate and is not
painted, so its own side face is what should show in that band.

**Before blaming the viewer for a flicker, measure the model for overlapping solids with coincident
faces.** The script ends by reporting any that remain, so this is checkable rather than assumed.

#### Drawers: SELECTABLE, and they finally look like drawers — 2026-09-07

The supplied bay was ONE `drawer_stack` mesh with ten thin `drawer_pull_*` floating 12.7mm in front
of it, so it read as a flat charcoal slab and could not be configured at all.

**The tier pitch was MEASURED, not assumed:** the ten pulls sit at an exact **3.250" pitch over a
32.50" bay** — ten tiers, dead regular. Avalo's three drawer modules (3" / 6" / 10") therefore
occupy 1, 2 and 3 tiers, and a layout is any `(a, b, c)` with `a + 2b + 3c = 10` — the same
arithmetic already verified against all 430 AM part numbers, applied to a pitch read out of the
supplied file. That yields **14 layouts**, each a complete cart model
(`acseCart_<a>_<b>_<c>`, 37–52 KB) generated by `scripts/tools/rebuild-acse-cart.mjs`.

**An ATTRIBUTE, not components** (`ACSE_DRAWER_LAYOUT`, 14 picklist values). A layout is one choice
about one cart; components would need drawer part numbers and prices the ACSE sheet does not
publish. **No product is created, so no decision-table refresh is needed** — worth knowing, because
it makes a layout change deployable without the UI-only step.

**Values are DESCRIPTIVE (`2 x 3in + 1 x 6in + 2 x 10in`), never DR codes.** RCASandbox has no ACSE
family at all (205 steps across ~78 families — `MEDICAL`, `MEDICATION`, `NEXSYS_*`, `CARELINK`, … —
and its `Medical` `Storage` step has zero options), so a `DR###` here would be fabricated, and a
fabricated part number looks real on a quote.

The drawers now render as a dark **carcass** with individual faces, a 5mm gap between them and a
full-width pull per drawer — the gap reading as shadow against the carcass is what makes ten
drawers look like ten drawers instead of one slab.

`build-drawer-metadata.mjs` emits the style rules AND the `12-drawer-layout.apex` that creates the
attribute, both from `drawer-layouts.json` written by the model generator — so a picklist value
cannot exist without a model behind it, and it throws if one does.

**A GROUP-targeted colour rule is what reaches a component.** Once the handle became a component its
meshes scope to `ACSE-HDL-L` / `Handles`, never to `frame`, so the cart's frame-targeted colour rule
could not touch it however the node pattern was written. One extra rule per solid colour targeting
`Handles` covers both sides. Generalise: **moving a part from the base model into a component
silently breaks every frame-targeted style rule that used to paint it.**

#### A BUNDLE'S COMPONENTS MUST NOT BE BROWSABLE — 2026-09-07, and every setup script caused it

Browse Catalog → Hardware Catalog → **Clinical Carts listed 41 products**: two bundles and
thirty-nine of their own accessories. Every setup script in `data/demo/` links each product it
creates into a `ProductCategory`, because `ProductCategoryProduct` is what makes a product findable
in Add Products — correct for a bundle, wrong for a component, which is chosen inside the
configurator and never browsed. Adding one directly produces a loose quote line belonging to no cart.

`data/demo/avalo-acse/13-hide-components-from-catalog.apex` removes the link from anything that is
some bundle's `ProductRelatedComponent.ChildProductId` and is not itself a `Type = 'Bundle'`
(a sub-bundle a rep may legitimately sell alone stays). **65 rows removed org-wide**; every
catalogue kept its own top-level products, and Clinical Carts is now the two carts.

**Safe because catalogue membership only drives the Add Products picker.** A component is resolved
during configuration from `configure`'s own `productComponentGroups[].components[]`, and the
fallback (`getAddableProductRefs`) resolves by ProductCode over Product2/PricebookEntry/
ProductSellingModel. Neither reads the category. Sellability is untouched, and re-running a
family's products script re-adds the links.

**Applies to every future setup script: link the BUNDLE to a category, never its components.**

#### Hotspot dots are OCCLUDED by the model — 2026-09-14

User-reported on the Medical Cart: dots for mounting points on the FAR side drew over the model, so
from the front you saw and could click a back-panel dot and the part appeared behind. It read as the
dots "floating". Dots are DOM over the canvas and know nothing about depth, so this needed a real
test: `updateHotspotOcclusion()` casts one ray per hotspot from the camera to the anchor, with
`far` stopped `HOTSPOT_OCCLUSION_TOLERANCE` (0.03 model units) short of it so the surface the
anchor sits ON is not counted as cover; a hit from any mesh other than the hotspot's own part
(`entry.ownMeshes`, so a selected part never hides its own dot) hides it. **Anchors INSIDE the base
product's body are exempt** (`entry.interior`, from `frameBodyBox()` shrunk by
`HOTSPOT_INTERIOR_INSET`, computed WITHOUT the attached options) - a drawer insert's mounting point
is behind a surface from every angle, so "occluded" would mean "never shown"; it stays visible as
before. Slot-mode rack modules sit inside the frame box too, so they are unaffected. **The ray alone
was not enough** - the user's next screenshot still showed dots on faces seen EDGE-ON (the ray skims
past the surface and reaches the anchor), which still read as floating. So a **facing test** runs
first: each non-interior anchor takes the outward normal of the nearest face of the body box
(`mountingFaceNormal`, within `HOTSPOT_FACE_SNAP` 5cm), and the dot hides when
`normal · toCamera < HOTSPOT_FACING_MIN` (0.12, ~83°). A box-face normal is exact for a cart and an
approximation for anything rounder; good enough, and it needs no authored data. Re-run only when
the camera's world position/quaternion changes, and skipped while Arrange is active so every dot
stays draggable.

**Third round, same day - THE DOT WAS NEVER AT THE MOUNTING POINT, and that was most of the
"floating".** Two facts, both true since hotspots were built on 2026-08-23: the dot tracked
`entry.object`'s world position; and `placeAt()` moves the object's ORIGIN so that its bounding-box
base centre lands on `Position__c`. So an UNSELECTED anchor (an empty group placed AT the authored
point) drew the dot at the part's base centre - for a laptop tray that projects 30cm from the side
panel, that is in empty air beside the cart - and once SELECTED the dot jumped to the loaded model's
origin, a different point again (the user's two screenshots). `entry.anchor` is now computed once in
`prepareHotspotOcclusion()`: the part's base centre (`partBaseCentre`, from its world bounding box,
or the object position when it has no geometry, which makes selected and unselected agree) **clamped
onto the body's bounding box** (`Box3.clampPoint`) - i.e. the point where the part meets the body.
`hotspotAnchor()` serves that in normal use and the live object position while Arrange is active,
so a dragged part keeps its label. **Consequence to expect: in the Top preset the side-mounted dots
are hidden** (their face is edge-on to a camera looking straight down) and only top-mounted ones
show - correct for stickers, and the option list still selects everything.

**Fourth round: "interior" is decided by RAYS, not by the bounding box.** The push handles still
floated: `Position__c = ±0.3008, 1.0626, 0` sockets INTO the end panel (x ±0.3048), and the body's
box is wider than the panels (bumper and base plate reach ±0.33), so the box test classed both
handles as interior and exempted them from every test. `isEnclosed()` now casts six axis rays from
the anchor against the BODY meshes only (`ownerOptionCode()` separates body from parts): enclosed
only when all six hit. A drawer insert inside the bay hits on every side; a handle embedded in a
panel does not, because the outward ray meets only the panel's far side, which is back-facing and
ignored by the raycaster. `HOTSPOT_INTERIOR_INSET` is gone; `HOTSPOT_ENCLOSURE_REACH` (1.5) bounds
the rays. Also: meshes with `material.transparent && opacity < 0.5` are left out of the occluder
list, so a see-through slot-mode frame hides nothing - without that, every rack module would have
been occluded by its own frame. Caches (`hotspotOcclusionMeshes`, own-mesh sets, interior flags) are rebuilt in
`prepareHotspotOcclusion()` from `rebuildHotspots()`. The Jest three.js fake needed `Box3`,
`Raycaster`, `Quaternion` and a few `Vector3`/camera methods; the two hotspot-pill tests that were
already failing before this still fail, nothing new. Deployed to `RCA_ORG`, synced to the managed
copy; **not yet in a managed version** and the showroom needs a site republish to pick it up.

#### THE MEDICAL CART IS AN AI MODEL NOW (Rodin), AND THE VIEWER RENDERS LIKE A STUDIO - 2026-09-14

Context: the client (Harloff, a Capsa brand - `harloff.com` says they design and manufacture in-house in
Colorado Springs, so CAD exists and was asked for) called the demo models "unfinished". Three AI tools
were trialled on one catalogue photo (M-Series 6-drawer crash cart): **Tripo best** (sharpest, parts
trial, no free download), Rodin second (free Gen-1.5 download, the one actually used), Meshy worst
(casters melted). Rodin Gen-1.5 output: one 120k-tri mesh, 2K PBR textures, 10 MB, **already +Y up,
base-centre origin** - scale was the only normalisation (43.75in cart-only height from the product page).

`scripts/tools/medical-cart-rodin/build-harloff-cart.mjs` (run from the root; needs the
`@gltf-transform/core` + `sharp` devDependencies) turns
`data/demo/medical-cart/rodin-source/harloff_cart_simplified_16k.glb` into `medCartBaseCart`, both
handles, and the **14 `medCart_a_b_c` layout carts**. What it does, each a fix for something the user
saw on screen:

- **Mesh split by texture colour + geometry** into `end_panel_body` (paintable), `bumper` (outer ring
  only - caster housings are inboard and stay trim), `trim`, `tray`, `pull_chrome`, and the cut-out
  handle (`grip_left/right` - deliberately NOT `handle_*`, so the Handles colour rule leaves the grey
  plastic alone). Names were chosen so the EXISTING colour rules match with no metadata change.
- **Every classification boundary is a plane the triangles are CLIPPED at** (`clipAtPlane`).
  Deciding by centroid alone gave saw-tooth boundaries the size of the triangles; three "fixes" that
  did not clip all looked identical to the user.
- **Panels carry a red-neutralised atlas** (hue test `r - max(g,b) > 30`, so shadowed red and pink
  highlights both count) compressed to 205-255, times a creme `baseColorFactor` the colour rules
  replace. **No normal map** - Rodin's is noise and read as crumpled foil under gloss. The tray floor
  and the whole front face are **flattened** (position + normal) to kill the nameplate blob and dents.
- **Drawer layouts**: baked drawers cannot change, so each layout is the same cart plus a generated
  stack over the front - dark carcass plate covering the baked faces, then a face (`end_panel_drawer_*`,
  paintable) and silver pull per drawer. Bay measured off the mesh: 10 tiers at the old 3.25in pitch.
- **Simplify with `--lock-border`**, or decimation opens hairline cracks along UV seams that show as
  white "scratches". ~15-17k triangles; every per-triangle viewer path (raycast, drag) is priced on it.
- Accessory positions were remapped from the old cart's faces to the new (`remap-metadata.mjs`), then
  the user re-arranged and the panel values were written back verbatim; laptop tray and flashlight
  still overlap by the user's choice. Drawer inserts sit ON their tier (0.944 / 0.862) with the box
  back 3mm in front of the layout stack's pulls, no slot cap (it stood inside the open drawer), light
  grey body and materials set via gltf-transform - **`recolor-glb.mjs` only edits COLOR_0 and silently
  does nothing to a material-coloured mesh**. Accessory shelves scaled to 0.78 depth so they stop
  overhanging the front.

**Viewer (`product3dViewer`, shared code, at the user's explicit go):** sRGB output (`Color_Hex__c`
converted to linear when applied), a **code-generated PMREM studio environment** (grey room, bright
ceiling, softboxes - no HDR file), key + fill lights, `ENV_MAP_INTENSITY` 0.5 on every loaded
material. This reverses the 2026-09-07 revert on purpose: a real product model looked like cement
without reflections. Every step is guarded for the Jest fake.

**Hotspots froze on a dense model.** The per-frame occlusion ray walked every body triangle per dot.
Now: body meshes are excluded from the raycast (the facing test already hides the far side), only
add-ons are ray-tested, passes are throttled (`HOTSPOT_OCCLUSION_INTERVAL_MS`), the six-ray interior
test is cached per body model + anchor, and dot styles are written only on change (each write crosses
LWS). Still to confirm smooth by the user.

**Showroom: a TEXTURED model fails for a guest.** `GLTFLoader` decodes embedded textures with
`ImageBitmapLoader`, which `fetch`es a `blob:` URL; the site's CSP is `connect-src 'self'` (read from
the page's meta CSP - `img-src` allows blob:, connect-src does not), so the texture fails, the whole
model fails, the next URL candidate is the org-asset form and LWS throws "disallowed endpoint".
`preferImageTextureDecoding()` (read-only host only) unsets `createImageBitmap` so the loader uses an
`<img>`; `tryLoadGlb` also catches the synchronous LWS throw. **Unverified until the site is
republished.** Fallback if it still fails: data-URI textures.

**Process lesson that cost three rounds:** `node build.mjs | Select-Object -First 1` kills Node before
it writes the file (closed pipe), so the OLD file was deployed three times while I reported the fix
as done. Verify a model change by rendering the built file (`render-check.mjs`, a software rasteriser
that colours each mesh) and by comparing `StaticResource.BodyLength` to the local file - never by the
user's screenshot alone.

Pre-Rodin generated carts are kept in `data/demo/medical-cart/pre-rodin-generated-carts/`. Not
synced to the managed copy; not in a managed version.

#### Two viewer fixes and the demo video - 2026-09-21

- **Hotspots showed on every side of a bare cart.** The lag fix had emptied `hotspotOcclusionMeshes` of body
  meshes, and `updateHotspotOcclusion` skipped the whole pass when that list was empty - so with no add-on
  selected, nothing was ever hidden. The pass now runs whenever a body box exists; the triangle raycast alone
  is skipped when there are no add-ons. The body-as-box test (`HOTSPOT_BODY_ENTRY_FRACTION`) is what hides
  the far side, since a panel anchor inset from the wider bumper gets no face normal.
- **The bare, unpainted product flashed before the configured one**, in the configurator on reopen and in the
  showroom alike: `rebuildScene` added the frame to the scene as soon as it loaded, then loaded the options,
  then styled. `contentGroup` is now hidden while `buildSceneContent()` runs and shown once styled; cached
  assets resolve without yielding a frame, so later rebuilds never blank the canvas. Showroom needs a republish.
- **`scripts/tools/build-demo-video.mjs`** cuts the user's Game Bar recordings (`docs/demo-video/raw-*.mp4`,
  not for git) into `docs/demo-video/mosaic-demo.mp4`: browser chrome cropped (top 114 px), clips sped to fit
  a neural voice-over (msedge-tts, `en-US-AndrewNeural`), caption band, Mosaic title card, Infro Pro Tech outro
  (`docs/demo-video/infroprotech-logo.png`, `infroprotech.com`). ffmpeg and msedge-tts live outside the repo -
  `FFMPEG_DIR` / `MSEDGE_TTS_DIR`. Every drawtext path is relative to the work dir because a drive-letter colon
  inside a filter option needs two levels of escaping; and inside `overlay`, `H` is the main input and `h` the
  overlay, unlike `drawtext`. The 3:57-4:04 stretch of the main recording (address-bar suggestions, bookmarks)
  is deliberately never used.
- **`--generic`** (2026-09-24) builds `docs/demo-video/configurator-demo-generic.mp4` for the user's personal
  Upwork profile: no "Mosaic" name or logo (title card and VO say "3D Product Configurator for Salesforce Revenue
  Cloud") and no Infro Pro Tech outro - it ends on the Accepted scene with a fade. `mosaic-demo.mp4` is untouched.

#### CAD IS COMING - the STEP -> GLB click workflow is verified, 2026-09-15

Harloff's lead agreed to send CAD; STEP (.stp, AP214/AP242) was requested, cart assembly as one
file plus each accessory as its own. **The AI route above is the fallback, not the plan.**

**FreeCAD 1.1.3 portable** does the conversion with four clicks and no code, and the user does this
part. It lives at `C:\Users\Aadhar Agarwal\FreeCAD\FreeCAD_1.1.3-Windows-x86_64-py311\bin\FreeCAD.exe`
(company laptop, no admin: the portable .7z was unpacked with a portable `7zr.exe`, no install).
Verified on three public samples (single part, the CAx-IF `as1` nine-part assembly with colours,
a curved link rod), each inspected with `inspect-glb.mjs`:

- File > Open the .stp, and in the STEP Import Settings dialog **untick "Ignore instance names"**
  (leave compound merge off). Then select the root in the tree, **File > Export** (not Save), type
  glTF, name it `.glb`. Selecting a sub-part and exporting gives that part alone.
- The GLB keeps the **full assembly tree with part names**, per-part colours from the STEP, comes
  out in **metres, Y-up**, with clean tessellation (a curved rod: 3k triangles, 92 KB). Nothing
  here needs the cut/flatten/neutralise machinery the Rodin cart needed.
- A part exported on its own keeps its **assembly placement** (not origin-centred). That is useful,
  not a problem: read it before normalising and it is the exact `Position__c` for free.
  `normalize-glb.mjs` centres it afterwards; `placeAt` uses the bounding box regardless.
- **Scale comes from the STEP's declared unit** - the link-rod sample is genuinely 5 mm in its
  file. Confirm the cart's height against the catalogue (43.75 in) before authoring anything.

Files go in `data/demo/medical-cart/cad/` (empty now; samples deleted). Division of labour agreed
with the user: they do the click work (FreeCAD, Setup, Arrange), Claude reads every file and does
the mapping, metadata, deploy and render checks. The file is the context; nothing has to be
explained across the boundary.

#### Hotspot dots START HIDDEN — 2026-09-07

`hotspotsVisible` now defaults **false**. The first thing anyone should see is the product, and on a
real product line the dots outnumber it. It matters most in the guest showroom, where a customer is
being shown what they are buying and has no idea what a dot means. The header toggle is not gated on
`readOnly`, so nothing becomes unreachable and RCA's option groups still select every component.

#### COMPONENT ATTRIBUTES NEVER REACHED THE PAYLOAD — quote documents printed "Standard" — 2026-09-07

`describeConfiguration` queried `QuoteLineItemAttribute WHERE QuoteLineItemId = :root.Id` — the
**root line only**. An attribute belongs to the product it describes, so a component's own attribute
lives on the COMPONENT's quote line, and none of them were ever read. A generated quote document
therefore printed _"Standard"_ against Storage Bin, Accessory Shelf and Tilt-Front Bin Unit while
the cart's own Divider Kit Colour appeared correctly — the tell that it was a scope bug, not a
rendering one.

Fixed by gathering the component line Ids and querying `WHERE QuoteLineItemId IN :ids` (the
documented way round `QuoteLineItemAttribute` rejecting relationship filters). **Nothing downstream
changed**: `QuoteDocumentController` already pairs an attribute to a row through its Style Rule's
`Target__c`, which names the option code, so the values route themselves once present. Verified
live — a real bundle line now carries all 8 attributes including `ACSE_BIN_SIZE`,
`ACSE_SHELF_TIERS` and `ACSE_TILT_BIN_COUNT`.

**Same root cause as the bridge bug of 2026-09-06** (`extractAttributeValues` read the root only).
When attributes moved onto components, every consumer that read "the line's attributes" silently
narrowed — check each one rather than assuming the move was contained.

**THE FINGERPRINT MOVES WHEN THE PAYLOAD'S SHAPE CHANGES.** `configurationFingerprint` hashes the
payload, so both already-signed tokens immediately reported drift and would have told customers
"this quote has changed since you accepted it" when nothing had. Re-stamped
`Signed_Configuration_Hash__c` on both (that field only) — the same repair the `capturedAt` bug
needed. **Any future change to the payload's shape must re-stamp signed tokens in the same change.**

#### ATTRIBUTE-BASED PRICING - built 2026-10-05..08, and four traps that each looked like "it doesn't work"

`data/demo/avalo-acse/18-attribute-pricing.apex` (in the seed resource, after 16) prices Medical_Cart attributes
through RCA's own Standard Attribute Based Adjustment schedule: 110 rules. Verified by repricing the demo quote:
a Red + `1 x 3in + 3 x 10in` cart went 8500 -> 8710, a Small bin 26 -> 22, an all-default cart stayed 8500. Prices
are placeholders. The A&E Bracket group is now `[1..2]` (left, right or both) in the org and in `03-bundle`.

1. **ONE RULE PER COMBINATION, NOT PER VALUE.** The decision table matches a single `AttributeAdjConditionsHash` of
   ALL the product's price-impacting attribute values (Equals), and RCA refuses a rule that omits one
   (_"Associate all price impacting attributes with the relevant Attribute Adjustment Condition"_). So a product's
   rule count is the PRODUCT of its priced attributes' value counts, each rule carrying the summed amount. A
   product with one priced attribute is cheap (bin, tilt, shelf, divider kits). The cart is priced on Lock x Colour
   x Drawer (3 x 4 x 8); Caster is deliberately NOT price-impacting, and 4 colours + 6 drawer layouts were set
   Inactive to keep the matrix small. To price more cart attributes, make them add-on COMPONENTS (own
   PricebookEntry, zero rules) rather than widening the matrix.
2. **DEVELOPER EDITION DATA STORAGE IS 5 MB AND THIS BLOWS IT.** Every record costs ~2 KB; a rule is 1 + N
   conditions + 1 adjustment. The first all-four-attributes matrix (672 rules, ~8 MB) put the org at 111%, the
   refresh failed `Storage_Limit_Exceeded` (read `DecisionTable.RefreshFailureReason`), and quote saves failed for
   the user. Budget storage before generating rules; `sf limits api display` shows `DataStorageMB` remaining.
3. **LEAVE `ProductSellingModelId` BLANK.** Configured quote lines carry no selling model and the table matches it
   with Equals, so a rule stamped with "One Time" never matches. The field is not updateable - recreate.
4. **AN `Amount` ADJUSTMENT IS A DISCOUNT.** +210 lowered the price by 210. Surcharges are stored negative.

**Diagnose with the pricing waterfall, not by theory.** Reprice: `POST /commerce/quotes/actions/place` with
`{"pricingPref":"Force","graph":{...Quote PATCH...}}`; then `GET /connect/core-pricing/waterfall/<lineId>/<executionId>`
where the executionId is the first half of `PricingProcessExecution.ExecutionTypeKey`. Step "Attribute Discount
Entries" shows the hash and every input it matched on - that is what found trap 3 after an hour of guessing.
`IndustriesPricingSettings.enableDebugPriceLogs` writes a `PricingProcessExecution` record per line priced and
eats storage: switch it off after use (it is off) and delete the records. The attribute table refreshes via
`GET /connect/core-pricing/sync/syncData` (async, can take minutes) or Setup > Decision Tables > Refresh.

The org's stock sample Leads/Cases/Solutions were deleted 2026-10-08 to recover storage.

#### Every accessory now has a REAL-WORLD colour — and the palette is data, not code

As supplied, twenty of the twenty-two ACSE accessories were a single grey (`#aaacb0`), so an IV
pole, a glove holder and a shelf were indistinguishable on the cart. `scripts/tools/recolor-glb.mjs`
rewrites `COLOR_0` for meshes matching a `Target_Node__c`-style pattern (and can drop a mesh from
the scene); `data/demo/avalo-acse/recolour-accessories.mjs` holds the palette — chrome for tube
stock, steel for brackets, medical red for sharps, charcoal for electronics, safety yellow for the
flashlight, creme for shelving, blue for storage bins, translucent for tilt fronts. **120 meshes
across 21 models.** The cart body is deliberately untouched: it has its own `ACSE_CART_COLOR`
mechanism and a baked colour would fight it.

**The green oxygen cylinder is REMOVED.** The product being sold is the holder; shipping a full
E-cylinder inside it states something about the order that is not true.

**THE SAME WORK WAS THEN NEEDED FOR `Avalo_Medical`, and mistaking one family for the other cost a
round trip.** The user reported "the green oxygen tank is still there and everything is colourless"
AFTER the ACSE recolour deployed. My first read was browser caching, and it was wrong — every ACSE
resource in the org matched local byte-for-byte, which should have been the clue that the screenshot
was not ACSE. The signal that settled it took one command:

```
acseOxygenTankHolder    back_bracket, base_cup, ring        <- fixed
avaloOxygenTankHolder   ... o2_tank #2f6b45 ...             <- still green
```

`avalo-accessories.mjs` now carries the same palette and draws **no cylinder** (the product is the
holder). **When a symptom persists after a verified deploy, check WHICH PRODUCT is on screen before
blaming the pipeline** — two families with near-identical carts are trivially confusable in a
screenshot, and "it must be cache" is the kind of answer that sounds complete and explains nothing.

**Verify a deploy by comparing `StaticResource.BodyLength` against the local file size** — one query
over the whole family, exact, and it distinguishes "did not deploy" from "deployed and something
else is wrong" in seconds.

**THESE FILES DEDUPLICATE VERTEX COLOURS — an in-place write recolours every mesh that shares the
buffer.** Because the supplied model was almost all one grey, the generator pointed many meshes at
ONE `COLOR_0` accessor: `mount_bracket` and `hook_*` on the IV pole shared accessor 2. Writing in
place therefore made the last rule win for all of them, silently. `recolor-glb.mjs` now **appends a
private colour buffer per recoloured primitive** and repoints it, so rules cannot alias. Check for
shared accessors before editing vertex data in any supplied asset.

#### A drawer insert goes IN a drawer — and that means you cannot see it

The NARC divider kits were authored at `y = 1.118` / `1.182` against a worktop whose top is
`1.1176` — i.e. sitting **on the lid** in light orange, which is what the user saw. They are now at
`0,0.9268,0`: the floor of the topmost drawer (bay bottom `0.1778` + 9 tiers of `0.08255`, plus 6mm
of drawer floor), fully inside the bay.

**SOLVED 2026-09-07 — the insert's own model carries an OPEN DRAWER around it.**
`data/demo/avalo-acse/build-drawer-inserts.mjs` wraps each supplied kit (untouched, via a node
translation) in a generated drawer: floor, sides, back, a face with a pull, and visible slide rails.
The assembly is authored sliding **220mm proud** of the cart face, so selecting a kit reads instantly
as a drawer pulled out with the kit in it.

Two alternatives were rejected and should stay rejected:

- _Leave it in a closed drawer._ Correct, and the rep sees nothing happen — a configurator that does
  not react to a choice reads as broken.
- _Swap the cart for an open-drawer variant._ The cart's model is already owned by
  `ACSE_DRAWER_LAYOUT`, and only ONE attribute may own a target's geometry; it would also multiply
  fourteen layouts.

**Measure the bay off `drawer_carcass`, not the worktop.** Using the worktop's underside and the
panel inner face includes the top-cap gap and yields a 3.6" tier instead of the real 3.25", putting
the open drawer an inch out of line with the stack it slides from.

**The two kits sit in DIFFERENT drawers** (tiers 10 and 9). They are deliberately not mutually
exclusive — the spec sheet shows a Standard kit and Half kits on one cart — so sharing a tier made
two open drawers occupy one space, which the placement verifier caught. The drawer face is also
sized to **one tier's pitch**, sides below it as a real drawer has: an overhanging face made
adjacent-tier drawers interpenetrate by 49mm.

`build-drawer-insert-metadata.mjs` writes the positions from what the model build actually produced,
so the number is never copied by hand. Verified: **21 parts, no interpenetration between any pair.**

**GIVING A PART A NEW MODEL CAN BREAK AN EXISTING COLOUR RULE — 2026-09-07.** The six
`ACSE_DIVIDER_COLOR` rules carried no `Target_Node__c`, which means "repaint every mesh in the
target". That was right while the target was a bare divider tray; the moment the kit's model gained
a drawer around it, choosing Cantaloupe painted the **drawer** Cantaloupe as well. It also made the
Standard and Half kits look identical — both rendered as one big coloured slab, hiding that one
fills a 16" drawer and the other only 8" of it (the models genuinely differ: 18x16 vs 18x8, exactly
as the manifest states). `build-divider-colour-rules.mjs` re-emits them with
`Target_Node__c = base|div_*` and verifies the pattern against the real model.

**Generalise: a blank `Target_Node__c` is a standing liability.** It means "everything", so it stays
correct only while the model stays single-purpose. Whenever geometry is added to a part, re-check
every colour rule that targets it.

The open drawer's face is also sized to **occlude the cart's own closed face behind it** — 2mm
wider per side, and seated 3mm higher so it spans the whole tier. It stays just under one tier's
pitch so two inserts in adjacent drawers still do not touch.

**THAT WAS NOT ENOUGH, and the reason is worth keeping.** The cart ALWAYS draws a closed drawer at
every tier — it cannot know an insert is selected, because its geometry is owned by
`ACSE_DRAWER_LAYOUT` and only one attribute may own a target. Measured, the open drawer spanned cart
`z -0.076..0.474` while that closed face sits at `0.238..0.254`: the face was _inside_ the open
drawer, so its pull showed through. Two changes fixed it:

1. **`SLIDE_OUT` 0.22 → 0.44** — full extension, so the drawer and its kit clear the slot instead of
   straddling it.
2. **`insert_drawer_slot_void`** — a dark cap across the slot mouth, sized to the drawer face and
   placed just in front of the closed one. Everything behind it is hidden and the result reads as a
   drawer pulled out of a dark empty slot.

**Derive the cap's offset from the model's OUTERMOST point, not its face.** The authored position is
measured against the assembly's max z (the drawer's own pull), so an offset computed from the face
landed 8mm short — inside the closed face's thickness, z-fighting instead of covering it. And the
cart's pull stands **12mm proud of its face**, so a cap flush with the face still left the handle
poking through; the clearance is +0.018, not +0.006. Only 29mm of the 406mm kit ends up hidden.

**`AVM-CART` was removed from the Clinical Carts category** (`data/demo/avalo-medical/10-hide-from-catalog.apex`).
Two near-identical carts side by side is a live hazard — it already caused one wrong diagnosis from a
screenshot, and in front of a prospect the wrong one is a click away. The CATEGORY LINK is dropped,
not the product: `IsActive = false` on a bundle whose components are still active is a half-state
that surfaces later, whereas this only makes it un-browsable and is undone by re-running
`02-products.apex`.

#### Divider Kit Colour MOVED TO THE DRAWER INSERT — 2026-09-07, and the user was right to ask

_"Shouldn't divider kit colour be an attribute of drawer insert as it changes the colour of those?"_
Yes — it is this file's own rule ("if the attribute would be meaningless when a component is absent,
it belongs to that component"), and a cart with no kit on it was still offering a Divider Kit Colour.
`15-divider-colour-to-component.apex` gives `NARC-STD`/`NARC-HALF` their own
`Configurable Drawer Inserts` classification and removes the attribute from the cart. The style
rules needed no change — they target the `Drawer Inserts` GROUP, which both kits are in.

**Known limitation, stated rather than hidden:** both kits can be on one cart, and the viewer keys
attribute values by definition Id alone, so two kits with DIFFERENT colours render the same colour.
RCA and the quote stay correct. The per-line fix is the one reverted on 2026-09-07 — bring it back
only if a product actually needs it.

#### A STYLING TARGET IS NOT AN OWNER — the document must key on the QUOTE LINE

Immediate fallout from giving Cart Colour extra targets so the handle and the insert's pull would
paint: the generated quote document printed **"Cart Colour: Champagne Metallic" as a property of
the Push Handle and of the NARC Divider Kit**. `QuoteDocumentController.populateItems` paired every
attribute to a row through its Style Rule's `Target__c`, which is exactly right for RENDERING
("paint these meshes") and exactly wrong for a DOCUMENT ("this row has this property"). One value
may legitimately paint several parts without describing any of them.

Fixed by carrying the owner: `buildPayload` now emits each attribute's **`quoteLineId`**, and the
document resolves that to a row first, falling back to styling targets only for payloads written
before the field existed. RCA stores a value on the line of the product it describes, so this is the
authoritative answer and it puts the value on exactly one row.

**Generalise: rendering and reporting need different keys off the same metadata.** Any future
consumer of `Configuration_Payload__c` should pair by `quoteLineId`, never by `Target__c`.

**Existing quote lines keep the value where it was saved.** After moving `ACSE_DIVIDER_COLOR` onto
the kits, a quote configured beforehand still carries that row on the CART's line, so the document
correctly shows it against the cart. It moves to the kit's own line the next time that quote is
reconfigured and saved — nothing to repair, and the new behaviour is visible on any new quote.

#### A THIRD TARGET NEEDED ITS OWN COLOUR RULE — the pattern is now unmistakable

The open drawer's `insert_drawer_pull` stayed factory grey while the whole cart recoloured, for the
same reason the handle did: its meshes belong to the KIT's model, so they scope to
`NARC-STD` / `Drawer Inserts` and **no frame-targeted rule can ever reach them**. What the cart's
colour attribute paints is now, deliberately, three targets:

| Target           | Nodes                                                                           |
| ---------------- | ------------------------------------------------------------------------------- |
| `frame`          | `end_panel_*\|bumper\|drawer_pull_*` (solid) / `bumper\|drawer_pull_*` (accent) |
| `Handles`        | `handle_*`                                                                      |
| `Drawer Inserts` | `insert_drawer_pull`                                                            |

**Every time geometry moves out of the base model into a component, audit the colour rules.** It has
now happened three times — handle, drawer insert, and the insert's pull — and each time the symptom
was one part keeping its factory colour while everything else changed.

#### EVERY PICKLIST DEFAULTS TO ITS OWN FIRST VALUE — 2026-09-07

Defaults had been picked one at a time as each attribute was built, so Configure opened on "Keyless"
with "Core" listed above it. `16-default-to-first-value.apex` aligns every product-level default to
the first ACTIVE value by Sequence — generic, so it covers every family and keeps working as
attributes are added.

**Order matters, because a blanket rule overwrites a deliberate per-product one:**

1. `17-order-drawer-layouts.apex` — the layouts were sequenced in the order the arithmetic
   enumerates them, starting at an unusual cart. Re-sequenced by number of 3" drawers descending, so
   the list reads sensibly AND "10 x 3in" leads — which is also the layout baked into the bare cart
   model as its pre-attribute fallback, so the two agree.
2. `16-default-to-first-value.apex`.
3. `../avalo-medical/09-accessory-positions.apex` **last**. Avalo Medical stores each accessory's
   packed cart FACE as its `AM_POSITION` default, so "first value" flattened all fifteen back onto
   one panel. Caught by reading the script's own output rather than by looking at the render.

#### A FIXED-QUANTITY COMPONENT MUST NOT SHOW AN EDITABLE QUANTITY BOX

Every accessory was created `IsQuantityEditable = true` with `MinQuantity = MaxQuantity = 1`, so RCA
rendered a spinner that could only ever hold the value it already had. A control that cannot change
anything is worse than no control — a rep tries it, nothing happens, and doubts the configurator.

`data/demo/avalo-acse/14-lock-single-quantities.apex` sets `IsQuantityEditable = false` and **nulls
Min/MaxQuantity in the same update** — they are rejected once quantity is fixed, which is the exact
opposite of the constraint that applies while it is editable. Driven off `MaxQuantity <= 1` rather
than a list, so it names no product and leaves genuinely multi-quantity components alone: Storage Bin
keeps its ceiling of 5 and the NARC kits 4, per the manifest's "up to 5 across". **22 locked across
every bundle in the org**, including the rack and workstation, which had the same wart.

#### "Your context has expired" AFTER IDLING IS RCA'S, NOT OURS — checked, not assumed

Confirmed by grep: the string `expir` appears nowhere in `product3dViewer`, `configuratorBridge`,
`ConfiguratorApiService` or `ProductConfigProvider`. Structurally it cannot be ours either —
`RcaBridge` opens a **fresh `load-instance` context per mutation** and never caches one, and
`getState()` deliberately threads no context at all. There is nothing on our side with a lifetime to
expire. It is the native Data Manager's own configurator session (the documented TTL is up to 45
minutes, shorter in practice). The rep's recovery is Cancel and reopen Configure.

#### THE ₹ IS A UI-ONLY SETTING — there is no API field for it in a single-currency org

Confirmed by describing `Organization` in `RCA_ORG`: its only locale fields are
`DefaultLocaleSidKey` and `LanguageLocaleKey`, **both already `en_US`**, and there is no
`DefaultCurrencyIsoCode` (that field exists only in multi-currency orgs). **Currency Locale is a
separate setting from Default Locale** and is not exposed to the API or the Metadata API at all.

Fix is Setup only: **Setup → Company Information → Edit → Currency Locale → English (United
States) → Save.** Nothing in the repo or the data can change it, so do not go looking again.

### Avalo_Medical — the second real customer product, and TWO GENERIC CAPABILITIES it forced

Capsa's Avalo Medical cart, the product line behind their own 2D "Product Selector". Everything
below was read out of **RCASandbox** (`dgarg@capsahealthcare.com.rev.dev5`) **read-only — never
build there, and never make a callout from it.** It is the source of the product model; RCA_ORG is
the build target.

**Their product model is already metadata, and it is worth reusing wholesale.**
`Configurator_Step__mdt` (steps per family) and `Configurator_Option__mdt` (options, with
descriptions carrying real dimensions, quantity limits, and `Position_Options__c` naming where each
accessory mounts — Left/Right, or Back for the Cardiac Board). 22 product families live in it.

**Their RENDERER is what must not be copied, and it is the clearest argument this project has for
invariant 3.** `byoCartPreview` composites a photograph per colour × height
(`Tiers_<COLOR>/<COLOR>/<COLOR>-<height>.png`) with drawer PNGs absolutely positioned over it:
nine hardcoded `import BASE_EB from '@salesforce/resourceUrl/Tiers_EB'` statements, a hand-tuned
`topPositions = [47, 81, 115, …]` pixel table, a second set of offsets in a mobile media query, and
one fixed camera angle. A new colour is a JS edit and a deploy; a new product line is a new
`capsa<Product>Build` LWC, which is why **there are ~22 of them**. Accessories are never drawn at
all — `previewDrawers` is the only overlay it builds.

**THE PART NUMBER IS THE CONFIGURATION.** Every stocked cart is
`AM<height><type>-<colour>-<lock>-DR<a><b><c>`, where a/b/c count the 3", 6" and 10" drawers and
**a·1 + b·2 + c·3 == height**. Verified against all 430 AM ProductCodes in RCASandbox with zero
exceptions. A 3" drawer occupies one tier, a 6" two, a 10" three; fill order is fixed (3" at the
top, then 6", then 10"), so the counts alone determine one exact layout. `DR112` on a 9-high is
Tier 1 → 3", Tier 2 → 6", Tier 4 → 10", Tier 7 → 10" — which reproduces their own summary screen
character for character. Note a combination can satisfy the arithmetic and still have no
`Product2` behind it: that is their "unlisted cart, no quote line" warning, and it depends on the
whole code (colour and lock included), not just the drawer counts.

**Geometry is DERIVED, not traced.** Their HEIGHT options publish 36" / 39.5" / 43" at a constant
31"W × 24"D. Those differ by exactly 3.5" — one tier. Caster 5" + rail + 10 tiers + worksurface
lands on 43.0 to the millimetre, and on 39.5 and 36.0 as well, so the tier pitch is the only value
satisfying all three at once. `scripts/tools/build-avalo-models.mjs` +
`avalo-accessories.mjs` + `glb-builder.mjs` generate **63 models, ~2 MB** from it: 3 cart bodies,
35 drawer stacks (one per valid DR code), 6 handles, 16 accessories. The generator prints each
part's `Position__c` (its base centre), so authoring metadata is copying a number rather than
measuring against a photo.

**Modelling decisions worth not re-litigating:**

- **Height is a COMPONENT (a `[1..1]` group of three body products), not an attribute.** The
  drawer-layout attribute then lives on each body product and offers only that height's legal
  layouts, so an invalid cart is **structurally impossible**. The alternative — three drawer
  components with quantities — needs `a+2b+3c=h` enforced by a `ProductConfigurationRule`, which
  this file already records as **not API-creatable**, on top of `MaxBundleComponents` not being
  enforced. Structure beats a rule we cannot deploy.
- **Each DR code is a pre-generated drawer-stack model**, swapped by attribute value. This is why
  the viewer needs no quantity/repetition logic at all. Affordable only because models are
  generated — 35 stacks are a loop, not an artist.
- This **retires the "attribute must not replace the frame's geometry" revert** recorded further
  down. That revert happened because slot-stacking assumed a fixed axis while the frame changed
  shape; with the drawers baked into their own model there is no slot stacking left to break.
- **TWO PAINT SCHEMES, and the option labels say which.** "Extreme Blue (EB)" paints the end
  panels; "Light Creme with Extreme Blue Fillers (LCB)" leaves them creme and colours only the
  fillers and foot bumpers. A single scheme cannot match both, and both appear in their
  photography.

#### `Target_Node__c` — a style rule can now repaint PART of a model (2026-09-06)

`applyAttributeStyling` repainted **every** mesh in its target, which is right for a monochrome
divider tray and wrong for anything multi-coloured — it turned the whole cart blue. New field
`Configurator_Asset__mdt.Target_Node__c` holds a mesh-name pattern; only `|` (alternation) and `*`
(wildcard) are special, matching is anchored and case-insensitive, and **blank keeps the original
whole-target behaviour** so every pre-existing record is unaffected.

Resolution, in `pickStyleColor`: most-specific target first (option code → group → catch-all), and
within a target **a node-patterned rule beats an unpatterned one**, so "bumpers are blue" wins over
"the cart is creme" without the author thinking about order. A patterned rule that does not match
returns null rather than falling through, which is what restores the model's authored colour when
an attribute is cleared. Mesh names come from the GLB — run `inspect-glb.mjs` to list them.

**The SOQL field list is the trap here**, and it bit immediately: adding the field without adding
it to `ProductConfigProvider`'s `SELECT` fails at runtime with
`System.SObjectException: SObject row was retrieved via SOQL without querying the requested field`,
not at compile time. Any future field needs both edits.

#### `Sku_Template__c` — composing a part number from attribute values (2026-09-06)

For manufacturers whose part number _is_ the configuration. New field on the **base product**
record holding a template like `AM{AM_HEIGHT}{AM_CART_TYPE}-{AM_COLOR}-{AM_LOCK}-DR{AM_DRAWER_LAYOUT}`;
each `{CODE}` names an `AttributeDefinition.Code` and is replaced by that attribute's value.
`ConfigurationSnapshotService.renderSkuTemplate` resolves values across the root line **and its
components** — necessary here, because the drawer layout belongs to the cart-body component, which
is exactly what makes an invalid height/layout pair unselectable.

An unresolved placeholder becomes **`?`**, not empty: `AM9MC-?-A-DR003` is visibly incomplete,
whereas dropping the segment yields `AM9MC--A-DR003`, which looks like a real part number and is
not. Blank template keeps the previous behaviour (root code + component codes joined with `+`).
`ProductConfigProvider.skuTemplateForProduct` is the lookup, keyed on ProductCode for the same
reason the family is.

**Both fields are deliberately product-agnostic** — neither mentions carts, Capsa or Avalo. That is
the bar for any future capability: if it cannot be described without naming a product, it belongs
in metadata instead.

A SKU template token may list **alternatives**: `{AM_DRAWER_LAYOUT_8|AM_DRAWER_LAYOUT_9|AM_DRAWER_LAYOUT_10}`
takes the first that resolves. Needed whenever one segment is supplied by a different attribute in
different configurations — here the drawer layout is a separate attribute per height, which is
precisely what stops a 9-high body being paired with a 10-high layout.

#### BUILT IN RCA_ORG 2026-09-06 — `data/demo/avalo-medical/`, scripts 01→05 then `build-metadata.mjs`

20 products (real Capsa part numbers, real USD prices from RCASandbox's standard price book,
priced at COMPONENT level: bodies at the median stocked cart for their height — 1438 / 1495 / 1697
— and each accessory at its own list price), 10 attributes with 71 Active picklist values,
2 component groups, 19 related components, 6 classifications, 27 product attribute definitions with
defaults, 1 flow assignment, and **101 `Configurator_Asset__mdt` records** generated by
`build-metadata.mjs`. Verified live: family resolves, 7 attributes, 104 value styles (20 carrying a
`targetNode`), 16 hotspot options.

**Four new traps, each a hard failure:**

- **`MinQuantity` is rejected on a component whose quantity is not editable** —
  _"Select 'Allow quantity changes' and then edit the minimum quantity."_ A fixed-quantity
  component (the `[1..1]` cart body) must set `Quantity` only and omit `Min`/`MaxQuantity`
  entirely. This is the opposite constraint to the already-documented "MinQuantity must be >= 1",
  which applies once quantity _is_ editable.
- **SOQL `LIKE 'AVM\\_%'` matched nothing.** The backslash-escaped underscore did not behave as an
  escape here; use a plain prefix (`LIKE 'AVM%'`). Because anonymous Apex rolls back entirely, the
  symptom was a `NullPointerException` on a later `Map.get` and **no trace that the earlier insert
  had ever run** — the rollback hides the real cause.
- **An Apex local named `json` shadows the `JSON` class.** Apex identifiers are case-insensitive,
  so `JSON.deserializeUntyped(json)` fails to compile with _"Method does not exist or incorrect
  signature: void deserializeUntyped(String) from the type String"_, which reads like a signature
  problem and is a naming one. Same applies to `date`, `string`, `system`.
  **And to `list`** — hit again 2026-09-06. `List<Object> list = new List<Object>();` fails with
  _"Unexpected token 'List'"_ pointing at the NEXT use of the type, which reads like a syntax error
  in perfectly valid code. The rule is simply: never name a local after a built-in type or class,
  whatever the case.
- **`ProductConfigurationFlow` has `Status`, not `IsActive`.** Filtering on `IsActive` is a compile
  error, not an empty result.
- **INSERTING A METHOD DIRECTLY BELOW AN `@AuraEnabled` LINE SILENTLY STEALS THE ANNOTATION.** Adding
  `skuTemplateForProduct` immediately after `getViewerConfigForProduct`'s annotation left the
  annotation decorating the NEW method, and the old one unexposed. It compiles, deploys and passes
  every Apex test — the only symptom is in the browser: _"Failed to load product configuration: No
  apex action available for ProductConfigProvider.getViewerConfigForProduct"_, and the 3D panel
  renders empty inside an otherwise working configurator. **When adding a method to a class with
  `@AuraEnabled` entry points, insert it after the previous method's closing brace, never between
  an annotation and its signature**, and check with
  `awk '/^  public static /{ if (prev !~ /@AuraEnabled/) print }  { prev=$0 }'` that only the
  server-side helpers come back unannotated.
- **A `[1..1]` component group warns on open until something is selected**, which greets the rep
  with a fault they did not cause and leaves the 3D canvas with nothing to draw. Fix with
  `ProductRelatedComponent.IsDefaultComponent = true` on the sensible default (here the 9-High
  body). Do NOT relax the group to `[0..1]` to silence it — that makes "a cart with no body" a
  legal configuration.

**Still manual before it will configure:** Setup → Decision Tables →
`Price_Book_Entry_Decision_Table_v2` → **Refresh**. Every new product needs it, there is no API
route (re-probed and confirmed 404), and until it runs `configure` returns _"We couldn't retrieve
the product and price information."_

#### ALL OF 2026-09-06's VIEWER/BRIDGE CODE CHANGES WERE REVERTED ON 2026-09-07 — read this first

Four LWC changes were built and deployed on 2026-09-06 for `Avalo_Medical`, then **reverted in full
at the user's explicit direction on 2026-09-07** and re-deployed. `product3dViewer`,
`configuratorBridge` and `rcaBridge` are back to their 2026-09-05 state, which is the state
`Avalo_ACSE` was demoed on. **Do not go looking for any of the identifiers below — none of them
exist**, and do not reinstate any of it without the user asking.

The reasoning, which should be respected rather than re-argued: `Avalo_ACSE` is the product being
demoed; its data model came from real spec sheets and works; the shared viewer code was proven
against it; and shipping unproven changes to shared code before a demo trades a real asset for a
speculative one. _"i just want how previously it was working because that was generic and also we
setup the Avalo ACSE High Cart there and it was working beautifully."_

What was removed, and the problem each was solving — so it can be rebuilt deliberately if a product
ever needs it, rather than rediscovered:

| Removed                                                                                                                                                                                                                                         | Was fixing                                                                                                                                                                                                                                                                                                                  |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `extractAttributeValuesByLine`, `state.optionAttributeValues`, `persistedOptionAttributeValues` / `channelOptionAttributeValues`, `attributeValuesFor(optionCode)`, `optionCodeForLine()`, the `optionCode` argument on `activeAttributeStyles` | `extractAttributeValues` folds every line into one `{ attributeId: value }` map, so **components sharing one attribute definition share one value**. Fifteen accessories with a `Mounting Position` moved together. Still true; `Avalo_ACSE` does not hit it because each of its attributes belongs to exactly one product. |
| `renderer.outputEncoding = THREE.sRGBEncoding` + `convertSRGBToLinear()` on style colours                                                                                                                                                       | The renderer defaults to Linear output in r128, so an authored sRGB hex and the same hex baked into a GLB render as two different colours and no single value satisfies both. Still true.                                                                                                                                   |
| The ambient + hemisphere + key + fill light rig                                                                                                                                                                                                 | A single directional light leaves every surface facing away from it flat. Reverted to ambient 0.6 + one directional 0.8.                                                                                                                                                                                                    |

#### "THE SUPPLIED MODELS ARE ALL BLACK" WAS A RENDERER BUG, NOT A MODEL PROBLEM — fixed 2026-09-07

The 22 `acse*.glb` files have **no `materials` array at all** — all 148 primitives carry no material
index, and every mesh instead carries a `COLOR_0` vertex-colour attribute. `GLTFLoader` therefore
hands each one `createDefaultMaterial()`, which is `metalness: 1, roughness: 1`. **A perfect mirror
in a scene with no environment map has no diffuse term and nothing to reflect, so it renders black**
however good the model is. Those files were carrying a correct 12-colour palette the whole time —
creme end panels `#ded6c4`, a `#c8beaa` bumper, `#6e7073` casters, a red sharps container `#c82828`,
a green E-cylinder `#467850` — and none of it was ever displayed.

`prepareLoadedModel()` runs once per asset in `tryLoadGlb`: it clamps a fully-metallic material that
has **no `envMap` and no `metalnessMap`** (i.e. one that could not show metal anyway) to
`UNLIT_METALNESS` / `UNLIT_ROUGHNESS`, and **clones the material per mesh**. The clone is not
cosmetic — `GLTFLoader` caches the default material _and_ its flat-shading/vertex-colour clones by
key, so one material object backs every mesh in a file; since styling mutates materials in place,
`Target_Node__c` could not have addressed a single mesh without this.

**Two plausible-sounding causes that are WRONG — checked in `lib/threejs-r128/GLTFLoader.js`, not
assumed, after being asserted wrongly first:** missing `NORMAL` is already handled (it sets
`flatShading = true`, ~line 2420, deriving normals in the shader, so `computeVertexNormals()` is
wasted work), and `COLOR_0` already sets `vertexColors = true` (~line 2479). Only the metalness is
load-bearing. **Read the bundled loader before theorising about what it does or does not do.**

`applyAttributeStyling` additionally **suspends `vertexColors` while a style colour is in force**
and restores the flag when it clears (`userData.originalVertexColors`). three.js MULTIPLIES
`material.color` by the per-vertex colour, so on these models an authored accent came out scaled by
whatever grey each mesh already was — one hex rendering at a different brightness on every part,
which reads as the colour being wrong rather than as it being multiplied.

**This is the one shared-code change made after the 2026-09-07 revert, and it was explicitly
requested.** It is product-agnostic: it names no product and fixes any GLB that omits materials.

#### An accessory's DEFAULT POSITION is packed, not authored — and `Back` never existed

**Everything from here to the end of the `Avalo_Medical` section is DATA — build scripts, generated
models, metadata records and setup Apex. It survived the 2026-09-07 revert, which took out only the
LWC changes.** It affects no other product: `Configurator_Asset__mdt` is scoped by
`Product_Family__c`, and the Avalo Medical products are components of `AVM-CART` alone. Note the
family is **not demo-ready** — the user judged its data model worse than `Avalo_ACSE`'s and chose to
demo ACSE instead.

Three faults, one symptom ("saari accessories ek saath hi stack ho rhi hai"):

1. **Every accessory was authored at `z = 0`** — the centre of the right-hand panel — so fifteen
   parts occupied one spot, differing only in height.
2. **`Back` was offered by the picklist and implemented by nothing.** Only Right and Left style
   rules were ever generated, so choosing Back silently left the part where it was.
3. **Sharps and glove dispensers had their axes swapped.** A quoted `4"L x 11"W` is 4" of
   PROJECTION and 11" ACROSS; mapping the 11" to +X made a sharps bin jut a foot out of the cart.

`build-metadata.mjs` now **packs** accessories onto three faces (Right / Left / Back) from the real
GLB bounds: widest-first, full-height columns first (an IV pole needs a clear column and there are
only four), every face tried at the natural height before any part is demoted a shelf. Rotation is
what lets one model serve all three faces — `0,180,0` mirrors to the left panel, `0,90,0` turns it
to face out of the back (a +90 Y rotation maps +X onto −Z). The back face is **`W/2` wide, not
`BAY_HALF_W`** — the back panel spans the cart's full width while the sides span only the chassis.

The packer also emits `09-accessory-positions.apex`, setting each accessory's
`ProductAttributeDefinition.DefaultValue` to the face it was packed onto. Without that every
accessory still defaults to Right and lands back in one heap however good the metadata is.

Two of sixteen still overlap when ALL are selected (a defib shelf and a pull-out surface both want
worksurface level on the same side) and the run prints them. That is honest: a real cart carries
four or five accessories, not sixteen, and hiding it would only lose the signal.

**`verify-avalo-placement.mjs`'s buried check is now PROPORTIONAL** (>50% of the part's volume
inside the cart), not "overlaps on all three axes". The boolean version flagged the push handle
every run — it sockets into the end panel by design — and a check that cries wolf on correct
geometry stops being read.

#### Handles are COMPONENTS now, which is why they finally render — 2026-09-06

They were an `AM_HANDLE` attribute and drew nothing, because an attribute swapping the frame's
model fights the drawer-layout attribute and one of the two is discarded in silence. "The handles
look wrong" meant there was nothing on screen to look at.

`08-handles.apex` creates `UG-AMHL` / `UG-AMHR` in a `[0..2]` **Handles** group — which expresses
the client's own None/Left/Right/Both set structurally instead of as a picklist. The model and its
height come from style rules keyed on the **cart body's own drawer-layout attribute**, not
`AM_HEIGHT`, so a handle can never sit at a height the cart is not; the three layout attributes are
mutually exclusive by construction, which is exactly the exemption the model-collision guard already
knows about. `10-retire-handle-attribute.apex` removes `AM_HANDLE`, because leaving it puts two
controls for one decision on the same screen — the same confusion as ACSE's "Storage Bin Size" on a
cart with no bin.

**`Product2.Type` has no `'Simple'` value** — its restricted picklist accepts only `Bundle`, and a
simple product is expressed by leaving it **blank**. `'Simple'` is rejected with
`INVALID_OR_NULL_FOR_RESTRICTED_PICKLIST`.

**`ProductSellingModelOption`'s product field is `Product2Id`, not `ProductId`** — unlike
`ProductCategoryProduct`, which really is `ProductId`. Both live in the same setup script.

**Still manual:** Setup → Decision Tables → `Price_Book_Entry_Decision_Table_v2` → **Refresh**, for
the two new handle products.

### Gate 5.5 — Attribute-type steps (real RCA Product Attributes)

Extends the metadata model and viewer to support a second kind of step alongside today's
option-based ones (checkboxes, add/remove `QuoteLineItem`s): a **picklist/radio attribute
step**, backed by RCA's actual attribute data model and changed via `updatedAttributes` on the
existing line, not by adding a new line.

**Step 0 — setup data (do this first, before anything else, every time this Gate is resumed):**
no real RCA Product Attribute exists on any demo product yet. Before the spike can test
anything, create one on `FRAME-TWR` (or another rack product) directly in `RCA_ORG`: an
`AttributeDefinition` (e.g. "Color", picklist type) + a few `AttributePicklistValue` records
(e.g. "Graphite", "Arctic White"), linked to the product via the appropriate product-attribute
junction, activated (remember the Known Traps entry above — `AttributePicklist(Value)` records
default to `Draft` and must be explicitly activated or Quote save fails later). **When the user
says "continue with Gate 5.5," create this setup data as the first action, before writing or
touching any spike script** — don't wait to be asked separately.

**Step 0 DONE 2026-08-22 — confirmed live in `RCA_ORG`.** Six `AttributeDefinition` records now
exist on `FRAME-TWR`, three of them `Picklist` type, deliberately covering every DataType
category the spike/build will need to handle:

| Label                    | DataType | Backing values                                   |
| ------------------------ | -------- | ------------------------------------------------ |
| Chassis Color            | Picklist | Graphite (default), Arctic White, Jet Black      |
| Mounting Style           | Picklist | Rack-Mount (default), Wall-Mount                 |
| Cooling Profile          | Picklist | Standard Airflow (default), High-Density Airflow |
| Requires Locking Door    | Checkbox | —                                                |
| Rated Load Capacity (kg) | Number   | —                                                |
| Warranty Start Date      | Date     | —                                                |

**The real object model turned out deeper than "AttributeDefinition + a product junction" —
confirmed live by working through the actual required-field errors, not assumed from docs:**

```
Product2.BasedOnId (lookup, optional)
  -> ProductClassification ("Configurable Rack Systems", Code required, Status='Active')
       -> ProductClassificationAttr (junction: ProductClassificationId + AttributeDefinitionId,
          + DisplayType, Sequence, IsRequired, Status — the classification-level "this attribute
          applies to this classification" association)
            -> ProductAttributeDefinition (junction: Product2Id + ProductClassificationAttributeId
               + **its own AttributeDefinitionId, which must equal the one on the
               ProductClassificationAttr it points to** — insert fails with
               INVALID_INPUT "AttributeDefinitionIds ... must match" otherwise. This is the
               product-level instantiation/override of the classification-level attribute —
               the row that actually makes the attribute appear on a Configure screen for this
               specific product.)
```

`FRAME-TWR` had no `ProductClassification` before this (`BasedOnId` was null) — one was created
fresh (`Configurable Rack Systems`) rather than reusing an existing one (`Configurable Vehicle` /
`E Commerce` / `Software` / `Thermal Interface Materials` / `Thermal Compounds` were already in
the org from unrelated prior work, none fit).

**`AttributeDefinition`, `AttributePicklist`, `AttributePicklistValue`, `ProductClassificationAttr`,
and `ProductAttributeDefinition` all have a required, directly-settable `Name` field** (`nameField:
true`, `nillable: false`) that describe output doesn't make obvious at a glance and that none of
this file's prior spikes needed — every one of these five inserts failed with
`REQUIRED_FIELD_MISSING: [Name]` until supplied explicitly. Don't assume a junction/definition
object either has no `Name` or auto-numbers it — check the describe's `nameField`/`nillable`
before assuming.

**The `AttributePicklistValue` Draft-default trap (see Known Traps) can be sidestepped entirely
by setting `Status = 'Active'` at insert time** — confirmed live: all 7 values here were created
with `Status: 'Active'` in the same DML statement and read back as `Active`, not `Draft`. The
existing Known Traps entry's uncertainty ("unconfirmed whether the button does anything beyond
the field flip") was about _fixing an already-Draft record after the fact_, a different
scenario — that part is still unconfirmed. Setting it correctly at creation avoids the question.

Setup script: `sf apex run --file <anonymous-apex>` against `RCA_ORG`, not left in the repo (data
setup, not deployable source — same posture as the rack's `Product2` catalog data at Gate 5).

**Spike RESOLVED 2026-08-22 — the full stateful flow works end to end. Everything previously
believed broken about it was a wrong payload shape on our side, not a platform defect.**

The user supplied Salesforce's official Configurator API guide (`docs/API GUIDE.docx`)
covering all eight stateful actions. Reading it corrected one fundamental mistake that had been
poisoning every earlier probe, including the ones this file previously wrote up as "platform
bugs". **All of those conclusions were wrong and have been deleted from this file.** What
follows is verified live against `RCA_ORG` on 2026-08-22.

### The one mistake that caused everything

**`path` addresses the node being acted on, INCLUDING ITSELF as the final element — it is not
the path to the parent.** For an add, the last element is the _new node's own_ `ref_` id (the
same value as `addedObject.id`), not the id of the line you want it under:

```jsonc
// CORRECT - path leaf is the NEW node's own ref id
"addedNodes": [{
  "path": ["0Q0hg...", "ref_8bee40d0_152c_49d8_9500_b3e218938c9e"],
  "addedObject": {
    "id": "ref_8bee40d0_152c_49d8_9500_b3e218938c9e",
    "SalesTransactionItemSource": "ref_8bee40d0_152c_49d8_9500_b3e218938c9e",  // self
    "SalesTransactionItemParent": "0Q0hg...",                                   // real parent
    "businessObjectType": "QuoteLineItem",
    "Product": "01t...", "PricebookEntry": "01u...", "ProductSellingModel": "0jP...",
    "Quantity": 1, "UnitPrice": 899
  }
}]
```

Parentage is expressed by the **`SalesTransactionItemParent` field**, not by the path. Every
earlier probe passed `path: [txnId, parentLineId]` — which addresses the _existing parent line_
as the node being created, and that is what produced `insufficient access rights on
cross-reference id` at `save-instance` (it was trying to overwrite an existing record's
identity). Passing `path: [txnId]` alone addressed the transaction itself, so the add was
silently a no-op — the "reports success, creates nothing" symptom. Both mysteries, one cause.

For `update-nodes` / `delete-nodes` on an **existing** record the leaf is that record's real
id, which is why `updatedAttributes: {"Quantity": 5}` on `path: [txnId, lineId]` always worked
— that path shape is correct for an update and wrong only for an add.

### Second required correction: `returnProductCatalogData` must be `false`

The guide's sample payloads set it `true`, but in `RCA_ORG` any mutation call carrying
`returnProductCatalogData: true` is rejected outright with `The ReturnProductCatalogData must
be false`. Send `false` (or omit it) on `add-nodes`/`update-nodes`/`delete-nodes`. Catalog data
is still obtainable from `configure`, which does accept it.

### Confirmed working, live — the whole flow

`load-instance` -> `add-nodes` (x N, reusing one context) -> `get-instance` -> `save-instance`,
against Quote `0Q0hg0000006aDhCAI`:

| Capability                                              | Result                                                                                                                                                         |
| ------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `load-instance` opens a session                         | `contextId` returned (field is `contextId`, **not** `transactionContextId`; takes `transactionId` only — passing `transactionLineId` is a `JSON_PARSER_ERROR`) |
| `add-nodes` with correct path                           | `success: true`, node visible via `get-instance`                                                                                                               |
| **Multiple sequential adds on the SAME reused context** | **All succeed** — no `DUPLICATE_ITEM_KEYS_FOUND`. Genuine multi-select works.                                                                                  |
| `save-instance`                                         | Persists every pending node at once as real `QuoteLineItem` records — verified by SOQL (2 lines -> 5 lines)                                                    |
| `delete-nodes` + `save-instance`                        | Removes them again cleanly (5 -> 2), quote restored                                                                                                            |
| `update-nodes` on a real attribute row                  | Value changed Arctic White -> Graphite, persisted                                                                                                              |
| **`executePricing: true` throughout**                   | **No pricing-procedure error at all** — `configuratorMessages: {}`                                                                                             |

### Attribute writes — the actual Gate 5.5 answer

Attributes are added as a **child node**, `businessObjectType: "QuoteLineItemAttribute"`, with
`path: [txnId, lineId, <newAttrRef>]`. The attribute-definition reference field is
**`AttributeKey`** (holding the `AttributeDefinition` Id) — _not_ `AttributeDefinition`, which
is what every failed earlier probe sent:

```jsonc
"addedNodes": [{
  "path": ["0Q0hg...", "0QLhg...", "ref_<newAttrRef>"],
  "addedObject": {
    "id": "ref_<newAttrRef>",
    "businessObjectType": "QuoteLineItemAttribute",
    "SalesTransactionItemAttrParent": "0QLhg...",   // the line the attribute belongs to
    "AttributeKey": "0tjhg0000004LPFAA2",           // AttributeDefinition Id
    "AttributeValue": "Arctic White",
    "AttributePicklistValue": "0v6hg00000052KYAAY"  // AttributePicklistValue Id
  }
}]
```

Confirmed live: adds cleanly, `save-instance` persists it as a real `QuoteLineItemAttribute`,
and changing it later via `update-nodes` (`path: [txnId, lineId, <realAttrRowId>]`,
`updatedAttributes: { AttributeValue, AttributePicklistValue }`) also persists. Re-adding the
same attribute twice correctly errors with _"A record with those field values already exists"_ —
so **check for an existing row and `update-nodes` it rather than `add-nodes` a duplicate.**

The earlier `UNKNOWN_EXCEPTION: Cannot invoke "java.lang.CharSequence.length()" because
"this.text" is null` was simply the server failing on a node with no resolvable `AttributeKey`,
made worse by the wrong `path` — **not** an unconditional platform NPE as this file previously
claimed. Field names come from what `configure` returns when reading a real attribute back
(`AttributeKey` / `AttributeValue` / `AttributePicklistValue` / `SalesTransactionItemAttrParent`);
**read an existing record's response shape first and mirror those exact field names** rather
than guessing from the sObject's SOQL field names — they differ (`AttributeDefinitionId` in
SOQL is `AttributeKey` in the configurator payload).

### Architectural consequence — supersedes the Gate 5 workaround

The `ConfiguredLineService` / `Database.insertImmediate` DML approach was built to route around
problems that **do not exist**. Its whole justification ("the APIs are stateless", "one add per
call", "multi-select is impossible", "nothing is ever saved") came from probing `configure`
alone while the real stateful family was 403-gated, then from probing that family with a
malformed `path`. With the correct payload:

- state **does** accumulate across calls on one context,
- multi-select **does** work,
- `save-instance` **does** persist,
- pricing **does** execute cleanly.

### MIGRATION DONE 2026-08-22 — `configuratorBridge` now runs on the real endpoints

`RcaBridge` no longer uses `ConfiguredLineService`. Every mutation is:

```
load-instance (fresh context)  ->  add-nodes | delete-nodes  ->  save-instance  ->  getState()
```

**A context is strictly single-use — this is the one rule that will corrupt data if broken.**
`save-instance` does **not** clear the context's pending delta: confirmed live by saving twice
on one context with no second mutation, which re-applied the first add and produced a duplicate
line (2 -> save -> 3 -> save again -> 4). So `RcaBridge` opens a fresh `load-instance` context
for every single mutation and never caches one. Reads deliberately use `configure` instead of
reusing a mutation context, both because a saved context reports stale counts and because
`configure` is the only action that returns catalog data.

Also changed: `ConfiguratorApiService.callAction(action, requestJson)` replaces the
single-purpose `configure()` method (allowlisted action names, since the value is concatenated
into a callout URL); `ProductConfigProvider.getAddableProductRefs` now also returns `unitPrice`
to seed the added node.

Verified live through the **deployed** Apex path (Named Credential, not a CLI session):
add -> save took the test quote 2 -> 3 lines with `TotalAmount` 4497 (2999+599+899) and
`configuratorMessages: {}`; delete -> save took it back to 2. 62 Jest tests and 47 Apex tests
pass, 100% coverage on all project Apex classes.

`ConfiguredLineService` (and its test) **has since been deleted** — the real Configure sessions it
was kept as a fallback for have been clicked through many times. `configuratorBridgeSpike` is gone
too. **`threeJsViewerSpike` was ALSO deleted on 2026-09-04** — component, its `Gate_3_Three_js_Spike`
Lightning App Page and its tab, from both org and repo, at the user's request (they saw the stray
tab). Note the App Page and tab were never in the repo, so a destructive-changes deploy was needed
for those; delete the tab and page BEFORE the component, since the page references it. Every spike
component is now gone. The paragraph below records why it was previously kept, and no longer applies:
`threeJsViewerSpike` survived **deliberately**, at the user's earlier request, as a standing demo of
the rendering stack on its own Lightning App Page — it is the one spike component that is not
throwaway, so do not "tidy" it away.

Note `Database.insertImmediate()` remains the only way to write `QuoteLineItemAttribute` from
**Apex** (plain `insert` fails to compile: _"Argument must be of internal sObject type. use
insertAsync() or insertImmediate() instead"_) — relevant only if something ever needs to bypass
the API, not for the bridge itself.

**Done when — REVISED 2026-08-22.** The original criteria below assumed `product3dViewer` would
render its own attribute and option widgets. That is no longer the architecture: RCA's native
Attributes Panel and Option Groups own every selection, and the viewer is the 3D surface that
reacts (see the ARCHITECTURE entry in Known Traps — two selectors on one screen is what caused
"entity is deleted"). Criteria restated to match:

- [x] Real RCA Product Attributes exist on the demo product, authored as org data, with three
      Picklist types among six covering Picklist/Checkbox/Number/Date.
- [x] `Configurator_Asset__mdt` + `ProductConfigProvider` + `docs/viewer-config.schema.json`
      describe attribute-value styling, assembled entirely from metadata (`Attribute_Code__c`,
      `Attribute_Value__c`, `Color_Hex__c`, plus `Step_Key__c` reused as the styling target).
      Live `getViewerConfig('Sample_Tower')` output validated against the schema.
- [x] Changing an attribute in RCA's native panel re-renders the 3D model, driven by the
      `lightning__productConfigurator_notification` channel — RCA's own statement of the change,
      so invariant 5 holds.
- [x] Saved attribute values are read back on reopen, merged so an uncommitted in-session change
      is not overwritten by a database read.
- [ ] **The offline demo cannot show attribute-driven rendering.** `MockBridge.applyAttribute()`
      exists and holds attribute state (seeded with each attribute's first authored value), but
      nothing calls it: the viewer's attribute pickers were removed so that RCA's Attributes
      Panel stays the only place attributes are set. Offline there is no such panel, so the
      no-org fallback shows options only. Outstanding, and the one item of this gate genuinely
      unfinished (Conventions require MockBridge stay first-class). Any fix must not put a
      second selector on screen against a real org.
- ~~`configuratorBridge` changes an attribute's value against RCA~~ — not needed: the native
  panel performs the write. The call shape is documented under Gate 5.5's spike section if a
  headless attribute write is ever required (Virtual Showroom, MCP).

Gate 5 confirmed live in the real configurator flow: click-to-select and deselect both work
from the 3D model and the option list, multiple options stay selected simultaneously, and each
becomes a real quote line. See "SOLVED 2026-08-18" below for the mechanism.

**Flow binding note:** leave `Native Configurator Context Id (experimental)` **blank**. Binding
it to `S01_DataManager.userContext.contextId` (the only context-ish value the flow exposes)
makes every call round-trip twice — the server rejects that id and `RcaBridge` silently retries
without it. It is a user-identity context, not a configurator session.

### Gate 6 — Quote line (IN PROGRESS, started 2026-09-04)

**What this gate is NOT.** Reopening Configure on a saved line already restores the exact
configuration, and has since Gate 5 — that is RCA's own relational persistence (child
`QuoteLineItem`s + `QuoteLineItemAttribute` rows), not something this gate builds. The user
correctly challenged an earlier description of this gate that implied otherwise. What RCA does
**not** keep is an image of the 3D view, or any single-field summary readable without walking the
component tree — which is what the order document (Gate 7), the Virtual Showroom (Gate 8) and an MCP
client (Gate 9) each need. That gap is the whole of Gate 6.

**Built and verified live 2026-09-04:**

- Three fields on `QuoteLineItem`: `Configured_SKU__c` (Text 128), `Configuration_Payload__c`
  (LongTextArea 131072), `Configuration_Snapshot_Id__c` (Text 18).
- `ConfigurationSnapshotService` — `saveConfiguration(quoteLineId, base64Png)` derives the SKU and
  payload **server-side from the database** and stamps all three fields; `saveSnapshot(targetId,
base64Png, fileName)` is the generic file writer underneath, reusable by Gate 7/8 untouched.
- `Configurator_User` permission set (see the FLS trap below).
- `product3dViewer`: `preserveDrawingBuffer: true`, `captureSnapshot()`, and a **Save Snapshot**
  button in the header, disabled with an explanatory tooltip when the quote line does not exist yet.

Verified against the real `Sample_Workstation` quote line: SKU
`WS-DESK+WS-CHR+WS-DRW+WS-KBD+WS-LAMP+WS-MON+WS-POT`, a 1053-char payload carrying every component
and both attributes, and **three consecutive saves produced 1 ContentDocument with 3 versions** and
a stable Id — S4.3's "superseded, not duplicated" satisfied.

**SKU and payload are derived in APEX, not passed from the viewer.** The button sends only the PNG.
The database is RCA's committed truth, so a value computed from it cannot drift from what was
actually saved, and no configuration logic lands in JavaScript (invariant 1). Attribute values are
deliberately excluded from the SKU — they would overrun 128 characters on a realistic bundle — and
are carried in full by the payload, keyed by the org-portable `AttributeDefinition.Code`.

**THE DUAL-SESSION RISK IS CLEARED — confirmed live 2026-09-04. Writing custom fields to a quote
line from INSIDE a configurator session is safe.** The concern was that the Data Manager, holding
its own cached copy of the transaction, would overwrite our three fields with the blanks it cached
when it commits on Save & Exit. It does not. Proven by timestamp on one real session:

| Time     | Event                                                                                  |
| -------- | -------------------------------------------------------------------------------------- |
| 05:00:00 | Save Snapshot wrote the three fields (snapshot version 4)                              |
| 05:01:22 | Save & Exit — Quote, bundle line **and all 6 component lines** stamped at this instant |
| after    | `Configured_SKU__c` still set                                                          |

The Data Manager wrote the record 82 seconds _after_ we did and touched every line in the
transaction, so it demonstrably committed over the top of our write and preserved the fields
regardless — i.e. **it updates the fields it manages, not the whole record.** Custom fields RCA
does not know about survive. This is what makes the in-flow Save Snapshot button viable, and it
also means any future feature may safely stamp its own custom fields mid-session. It does **not**
license writing RCA's _own_ option state that way — that is still the two-owner problem the
ARCHITECTURE entry forbids.

**S4.2 DONE 2026-09-04 — the three fields carry to Order Product.** `OrderItem` has a createable
**`QuoteLineItemId`** lookup, and RCA **does** populate it on quote-to-order (verified against the
org's existing orders: the quote-sourced order products have it, the ones created without a quote
do not). The same three fields now exist on `OrderItem`, filled by
`ConfigurationSnapshotService.applyQuoteLineConfiguration()` from the `OrderItemConfiguration`
trigger (`before insert, before update`).

Design points worth not re-litigating:

- **Before-trigger, not after** — the values are set on the record already being written, so there
  is no second DML and nothing that can re-enter RCA's own order-creation transaction.
- **Stored copy, not cross-object formulas.** A formula would let a later quote edit rewrite
  history on a placed order, which is wrong; and decisively, **a formula field cannot reference a
  Long Text Area**, so `Configuration_Payload__c` could never have worked that way.
- **Only fills a blank `Configured_SKU__c`.** A re-save must not overwrite a manual correction, and
  order products created outside a quote (most of them in a typical org) are skipped entirely.
- **The snapshot file is not duplicated** — the order product stores the same ContentDocumentId, so
  quote and order render the identical image.

Verified live: a real `OrderItem` inserted with a `QuoteLineItemId` came back carrying the SKU,
snapshot Id and 1053-char payload; an item with a pre-set SKU was left untouched; an item with no
source line was skipped. Both `QuoteLineItem` and `OrderItem` page layouts now show the three
fields in a **3D Configuration** section (a metadata-deployed field is not on any layout by
default, which is a separate thing from the FLS trap below — both have to be done).

Also outstanding: T4.1.3 (Apex test class — no Apex tests have been written for
`ConfigurationSnapshotService` or the trigger; coverage will be needed before packaging, though a
Developer Edition deploy does not enforce it).

### PRIOR ART FULLY DECODED 2026-09-04 — takeaways slide + transcript + deal-room screenshots

The reference is **"Product Showroom", an accelerator by "The Cloud Update"** (footer of their
portal reads _"Powered by The Cloud Update — RC Visual Configurator"_). Its five stated takeaways,
verbatim, with what each means for us:

1. _"The configurator is extensible — a custom LWC rides inside the standard flow and talks to the
   Data Manager **over LMS**; rules and pricing stay native."_
   -> **Our architecture is confirmed correct in every particular.** LMS is the
   `lightning__productConfigurator_notification` channel. Nothing to change.
2. _"**One mapping drives four renderers** — the quote-UI LWC, the headless MCP renderer, the Node
   portal, and the Salesforce Site portal."_
   -> Validates the metadata-driven model (`Configurator_Asset__mdt` as the single mapping). They
   render it in four places; we currently do two (flow LWC, Salesforce Site).
3. _"Native docgen can't embed dynamic images — a **docx post-processor** closes that gap on the
   order form."_ -> Second independent statement of this. Treat as settled: **Gate 7 needs a
   post-processor.**
4. _"A free Salesforce Site can host a customer-facing deal room with e-sign — **guest write limits
   are solved by a platform event consumed as admin**."_
   -> **TRIED AT S6.4 AND IT DOES NOT WORK IN THIS ORG — see the S6.4 section for the evidence.**
   The pattern (guest publishes a Platform Event, a system-context subscriber performs the write)
   was built in full and abandoned: platform events publish successfully here and are never
   delivered. Also note the premise is not quite right — a guest _can_ write via system-mode Apex;
   the pattern's value was isolation, not necessity. What remains true regardless: **do not grant
   the guest user object write access.** That is the guest-exposure widening the allowlist model
   exists to prevent and it is on the "stop and ask" list. `Showroom_Guest` still grants one Apex
   class and nothing else.
5. _"It's AI-agent-ready — MCP tools mint portal links and render drawings headlessly, so the LWC
   never needs to load."_ -> Gate 9 covers both link minting and rendering.

**From the transcript, confirming behaviour we had guessed at:**

- _"we always save a snapshot of that image that we're building as we're configuring"_ — capture is
  **continuous/automatic during configuration**, never a button. Ours being a manual Save Snapshot
  is what exposed the mid-session staleness bug.
- _"options are selected on the left and on the right at the same time"_ — matches our pill and
  checkbox two-way sync.
- OTP gating is optional per link (our S6.5), AR works on iPhone and Android (S6.3), and the site
  is a **free** Salesforce Site — _"no extra licensing is required."_

**Their deal-room UI, from the screenshots — worth matching, ours is plain beside it:**

- Header: brand mark + "DEAL ROOM", quote title, then **QUOTE # / PREPARED FOR / VALID UNTIL** as
  labelled columns, plus a status badge ("Presented").
- _"Your configured hardware"_ section, subtitled _"Drag to inspect the exact build you'll receive
  — every option shown is on your order."_ An **"Interactive 3D — drag to rotate"** affordance
  badge sits on the canvas, with a stop-turntable control.
- Product name + product code, then **every attribute and option as chips** (Arctic White,
  Hazardous-Rated, Precision Gripper, …).
- Order summary table with **PRODUCT / MODEL / TERM / QTY / UNIT / TOTAL**; the bundle parent
  carries a small **"3D" badge** and sits at $0 with components priced beneath (the pure-container
  bundle pattern already noted elsewhere in this file).
- **"Accept & sign"**: Full Name, Work Email, an explicit agreement checkbox
  (_"I agree that this electronic signature accepts the quote and its terms on behalf of my
  company"_), a signature canvas with **Clear**, and an **Accept & Sign** button.
- A **sticky bottom bar** showing "Deal total $150,000" and a **Review & Sign** call to action.

### Gate 7 — THE ORG ALREADY HAS A WORKING QUOTE PDF. Enhance it; do not build a parallel one.

**Correcting a wrong claim made 2026-09-04.** The Quote record page has a standard **Create PDF**
action that produces a complete, branded quote PDF today — IPT header, company address, created
date, quote number, prepared by/email, the full line table with List/Sales/Quantity/Total, then
Subtotal / Discount / Total Price / Grand Total, and a "Quote Acceptance Information" signature
block. It uses Salesforce's **classic Quote Template** engine (`quoteTemplateDataViewer.apexp`),
which is a different mechanism from the RCA/Industries Document Generation described below.

It was briefly recorded here that no such button existed. That was wrong, and the reasoning is
worth remembering: a probe found `QuoteDocument` count = 0 and concluded the capability was
absent. **`QuoteDocument` rows are only created by "Save to Quote" — previewing produces none**, so
zero saved outputs says nothing about whether the button exists. The part of that probe which would
have actually listed Quote's quick actions failed to compile and was dropped, and the conclusion
was asserted anyway. **Do not infer absence of a feature from absence of its output.**

**Consequence for the gate: the goal is to get the drawing into THE EXISTING PDF**, not to stand up
RCA Document Generation alongside it. The classic template engine renders **Rich Text Area** fields,
which is the only field type there that can carry a per-record image — ordinary field sections are
text only. So `Quote.Saved_Configuration__c` (Html, 32768, label "Saved Configuration") was added
to hold an `<img>` pointing at the snapshot's latest ContentVersion:

```
<img src="/sfc/servlet.shepherd/version/download/068…" alt="Configured product" height="260">
```

**PROVEN LIVE 2026-09-04 — THE 3D DRAWING RENDERS IN THE QUOTE PDF.** A custom Quote Template was
built in Setup with the drawing field dragged onto it (and the standard template
deactivated so the custom one is selectable); Create PDF then produced the normal branded quote
with the configured workstation drawn above the line table. **No DOCX post-processor is needed and
the RCA Document Generation route below is NOT required for Gate 7** — keep it only as reference
for the MCP/headless work later.

The field stores the markup without stripping the img tag (Salesforce only normalises `/>` to
`></img>`).

`ConfigurationSnapshotService.publishDrawingToQuote()` now writes this field on every
`saveConfiguration`, so the drawing keeps itself current with no rep action. It re-reads
`ContentDocument.LatestPublishedVersionId` each time: **the document Id is stable across re-saves
but the version Id is not**, so caching the version would silently print an old drawing. Width is
set (600) and height left off, so the aspect ratio survives whatever canvas size captured it.

`captureSnapshot()` briefly re-framed the shot to a fixed 3/4 view; that was built while capture
was automatic and was **removed with it**. It is WYSIWYG now — see the Known Traps entry on manual
capture for why re-imposing an angle would defeat the button's purpose.

**MULTI-BUNDLE FIX 2026-09-04 — the drawing field is REBUILT from every configured line, never
overwritten.** Found by the user asking what happens with two configured bundles on one quote.
`Saved_Configuration__c` lives on the **Quote** while snapshots are per **line**, and
`publishDrawingToQuote` used to assign a single `<img>` — so snapshotting a second bundle silently
replaced the first, and the PDF showed whichever line was snapshotted **last**. Order-dependent,
no error, and the rep had no way to see it had happened.

Now the method takes only `quoteId` and derives the whole field from
`QuoteLineItem WHERE Configuration_Snapshot_Id__c != NULL` on that quote, one `<img>` per line.
Rebuilding rather than patching means a second bundle appends, re-saving one line replaces only its
own image, and a field left wrong by an earlier save repairs itself — with no HTML parsing anywhere.
Same posture as `currentPayload`: derive from the database, never trust the stored field.

Captions are added **only when there is more than one drawing**, so the signed-off single-bundle PDF
is byte-for-byte unchanged. When several drawings share a product name — two lines of the same
bundle, which is the whole point of the fix — the caption gets `(1 of 2)` / `(2 of 2)`; distinct
products keep a bare name. Verified live on quote `0Q0hg0000007Pg1CAE`, which already carried two
configured Workstation lines: 2 images, 2 distinct captions, different ContentVersion Ids.

Product names are fetched by a separate `Product2` query rather than dot-walked off the line — these
RCA quote objects have rejected relationship access elsewhere, and an Id-keyed lookup cannot hit it.

**RENAMED 2026-09-04: `Configuration_Drawing__c` -> `Saved_Configuration__c`, API name and label
both.** The old label printed beside the image in the customer PDF and read oddly. A metadata
deploy cannot rename a field in place (a changed `fullName` creates a second field), so the
sequence was: create the new field + repoint `ConfigurationSnapshotService` + repoint
`Configurator_User` in **one** deploy, then `sf project delete source -m
"CustomField:Quote.Configuration_Drawing__c"`. **Deleting a field silently drops it from every page
layout and Quote Template that referenced it** — both had to be re-added by hand afterwards.

**Remaining for Gate 7 is presentation only**, all in the Quote Template editor: the image must sit
in a **one-column** section (in a two-column section it does not render at all), plus the ordinary
polish — logo, the duplicate address blocks, and trimming the line-item columns.

### Gate 7 — DOCUMENT BUILDER IS THE ANSWER, 2026-09-05. It supersedes the classic template.

**The classic Quote Template above still works and is kept as the fallback, but the modern route is
Revenue Cloud's Document Builder** (Setup → Feature Settings → Revenue Cloud → Document Builder).
It is a THIRD engine, distinct from both the classic template and the DOCX doc-gen below.

**Do NOT press Create PDF and expect a Document Builder template.** Create PDF is the classic
engine (`quoteTemplateDataViewer.apexp`) and has no knowledge of Document Builder; deactivating
classic templates does not redirect it, it only makes Create PDF fall back to the Standard
Template. The Document Builder button is **`GenerateQuoteDocument`** ("Generate Quote Document"),
already on the Quote layout here but at sortOrder 36, i.e. buried at the bottom of the ▾ overflow.
It also needs the **`DocumentBuilderUser`** permission set — `DocGenUser`/`DocGenDesigner` are NOT
enough and were the only two assigned.

**THE TEMPLATE IS A `FlexiPage`, NOT A `DocumentTemplate` — this is the single most useful fact
here.** Creating a quote template in Document Builder produces **no `DocumentTemplate` record at
all** (`SELECT ... WHERE Type = 'Web'` returns 0) and **no `DocumentTemplateSection` rows**, which
is why looking for it there finds nothing. It is `FlexiPage:Configure_3D_Quote`, `type`
`ServiceDocument`, `sobjectType` `Quote`, parent `runtime_sales_quotes__Quote_sd_L_default`.

Consequences, all good:

- **It is retrievable, diffable, deployable and packageable**, unlike the classic template — see
  the corrected trap on that below. `force-app/main/default/flexipages/Configure_3D_Quote.flexipage-meta.xml`
  is now in the repo.
- **The layout can be edited as XML instead of by dragging**, which is how the footer bug below was
  fixed. Retrieve, edit, deploy, then reload the builder tab.
- Regions are `header`, `main`, `footer` (plus `Facet` regions for grid columns). **Dropping a
  full-width section into the `footer` region renders "Something's not right with the header or
  footer. Your Salesforce admin can help."** That happened live — two custom sections were dragged
  into the footer instead of the body. Content belongs in `main`; the footer is a thin repeating
  strip only. The stock page-number component there also printed a literal `##` rather than a
  number, so `includeFooter` is now `false` and the footer region is empty.
- **`visibilityRule` works on a `fieldInstance`, and it is how blank labels are suppressed.**
  `<criteria><leftValue>{!Record.BillingName}</leftValue><operator>NE</operator><rightValue></rightValue></criteria>`
  deploys and survives a round-trip retrieve. A compound address field is keyed off its `Street`
  component instead (`{!Record.BillingStreet}`), since the compound field itself is not a usable
  left value.

**CUSTOM SECTIONS ARE LWCs WITH `<target>lightning__ServiceDocument</target>`** — proved by deploy
probe (the bogus `lightning__ThisTargetDoesNotExist` is rejected with _"is not a valid TARGETS"_,
so the success means something). **A custom section receives ONLY `recordId` (the Quote Id) and
`objectApiName`** — established by rendering a probe that printed every plausible property into a
real generated PDF; `data`, `record`, `sectionData`, `parentRecordId`, `documentId`, `templateId`,
`sectionId`, `context` and `value` all came back `(undefined)`. **An `<img src="/sfc/servlet.shepherd/version/download/<versionId>">`
renders correctly inside a custom section in the real PDF**, and so does ordinary CSS.

Built on that (all verified live against quote `00000033`):

| Component                   | Replaces                                                 | Notes                                                                                            |
| --------------------------- | -------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| `quoteConfigurationSection` | nothing — new                                            | Per configured bundle: 3D drawing, selected options, included components                         |
| `quoteLineTable`            | standard Quote Line Items **and** the totals field block | They must be replaced together — the columns and the totals have to agree                        |
| `quoteSignatureBlock`       | standard Signatures section                              | Prints the customer's **actual captured Virtual Showroom signature** when the quote is signed    |
| `quoteDocumentFormat`       | —                                                        | Shared service module (no template, `isExposed=false`) so both sections format money identically |

`QuoteDocumentController` feeds all three. Points worth not re-deriving:

- Configured bundles are found **structurally** (a top-level line other lines hang off), never by
  `Configuration_Snapshot_Id__c`/`Configuration_Payload__c` being populated — keying off those
  would make the section appear only where someone had pressed Save Snapshot.
- The payload is **derived live** via `ConfigurationSnapshotService.currentPayload()`, never read
  from the stored field, for the documented staleness reason.
- The image points at `ContentDocument.LatestPublishedVersionId`, re-read every call.
- **`Quote.AppliedDiscountAmount` is absent from the v64 Apex schema** and fails to compile with a
  misleading _"No such column"_ even though the REST API returns it happily. `Subtotal - TotalPrice`
  is the same number and needs no field.
- `@wire`, not imperative Apex: the generator renders and converts, and a promise resolved outside
  the framework lifecycle risks being snapshotted before it lands.
- Totals print **every row with zeros** rather than hiding empty ones. Hiding them was tried and
  the user rejected it — the block read as missing information. A blank _label_ is what looks
  broken; a printed `0.00` is a statement.

#### `page-break-inside: avoid` ON A BLOCK TALLER THAN A PAGE EMPTIES THE PAGE BEFORE IT — 2026-09-07

The generated PDF printed the header, the "CONFIGURED BUILD" heading, then **most of a blank page**,
with the build starting on page 2 and blank space under it again. Cause was one line in
`quoteConfigurationSection.css`: `.cfg-build { page-break-inside: avoid; }`, wrapping the product
name, the 3D drawing AND the whole parts table as a single indivisible box. The engine cannot fit a
box taller than the space remaining, so it moves the entire thing to the next page and leaves the
gap — and the taller the block grows, the bigger the gap. It was written for the two-row demo
bundles, where the block genuinely fit; a 21-part ACSE cart is taller than a page, so the rule can
never be satisfied and the space is simply lost.

**Make the SMALLEST correct thing atomic, never the section.** What actually reads wrong if split is
the product name separated from its drawing, and a table row split down the middle. So:

| Element                                          | Rule                                                                    |
| ------------------------------------------------ | ----------------------------------------------------------------------- |
| `.cfg-lead` (new wrapper: name + code + drawing) | `page-break-inside: avoid`                                              |
| `.cfg-row` / `.qt-row` (one table row)           | `page-break-inside: avoid`                                              |
| `.cfg-build`, the tables themselves              | **breakable** — they flow                                               |
| `thead` on both tables                           | `display: table-header-group` so the column header repeats overleaf     |
| `.cfg-eyebrow`                                   | `page-break-after: avoid` so a heading is never orphaned at a page foot |

**`overflow: hidden` is a second, quieter page-break hazard.** `.cfg-detail-wrap` carried it only to
round the header bar's corners, but it makes the card a self-contained box that a print engine
clips at a page boundary instead of continuing. Removed; square header corners are the cheaper
price. **Never put `overflow: hidden` on a container in a document-section LWC.**

`quoteLineTable` had the same missing header-repeat (its table was already breakable), so it got the
`thead`/`tbody`/`.qt-row` rules too. Its `.qt-foot` totals panel correctly keeps
`page-break-inside: avoid` — it is small and genuinely must not split, which is what that property
is for.

### Gate 7 — RCA Document Generation route (the fallback). Generation WORKS from Apex; image tokens do NOT.

**The blocker described further down (missing `OrderExtract`/`OrderTransform` Data Mappers) is
NOT a blocker — do not build them.** Document generation can be driven entirely from Apex with
token data supplied inline, per Salesforce's own sample. Confirmed end to end in `RCA_ORG`:

```apex
DocumentGenerationProcess dg = new DocumentGenerationProcess();
dg.Type = 'GenerateAndConvert';                 // also: Generate, Convert, MergePDF
dg.RequestText = JSON.serialize(new Map<String, Object>{
  'keepIntermediate' => true, 'title' => '…',
  'templateContentVersionId' => '068…' });      // the template DOCX's ContentVersion
dg.ReferenceObject = quoteId;                   // a STRING field
dg.TokenData = JSON.serialize(new Map<String, Object>{ 'productName' => '…' });
dg.DocGenApiVersionType = 'Advanced';
insert dg;                                      // async; Status goes InProgress -> Success
```

Result: `Status = Success`, and `ResponseText` holds the output ContentVersion Ids, comma
separated — **a DOCX and a PDF** ("Gate7 Probe Output.docx" 1112 bytes, ".pdf" 17224 bytes).
No Data Mappers, no Document Template record, no OmniStudio involved.

- **`SourceObjectId` rejects a Quote Id** (`id value of incorrect type`). Omit it; `ReferenceObject`
  is the plain-string field the sample uses.
- **`Type` picklist: `Generate`, `Convert`, `GenerateAndConvert`, `MergePDF`.** `Convert` being
  standalone matters — a DOCX we have modified ourselves can still be turned into a PDF natively.

**IMAGE TOKENS DO NOT WORK — confirmed by experiment, not by report.** The generated DOCX was
unzipped and inspected: all three text tokens merged correctly
(`Product: Workstation Desk 1600`, `SKU: …`, `Total: 2930.00`), while `{{IMG_configDrawing}}` —
given the ContentDocumentId the help docs say `src` accepts — was **replaced with an empty string**,
with no `<w:drawing>` element and no `word/media/` part. The token was recognised (consumed, not
left literal) but nothing was inserted. **The Salesforce help page describing image tokens is
wrong for this path, and the prior art's "native docgen can't embed dynamic images" is correct.**

**The post-processor does NOT need a ZIP/deflate library, and this is the design decision worth
keeping.** RCA's output is deflate-compressed, so reading `document.xml` would need inflate, which
Apex cannot do without a third-party package. Avoid the problem entirely:

- **Author the template with a real placeholder image already embedded** (sized and positioned in
  Word by an admin, once). RCA's generation carries that image part through to the output.
- The post-processor then **replaces only the bytes of `word/media/image1.png`**. It never needs to
  read or understand `document.xml`.
- A ZIP rewriter can **copy every untouched entry's compressed bytes verbatim** — preserving the
  original compression method, CRC and sizes from its header — and write the one replaced entry
  **STORED** (uncompressed). So no inflate and no deflate anywhere; only ZIP header parsing and
  CRC32, both straightforward in Apex.
- Then `Type = 'Convert'` produces the PDF from the modified DOCX, natively.

This keeps native docgen doing tokens, templates and PDF conversion, and confines custom code to
the single thing the platform genuinely cannot do.

### Gate 7 — earlier recon (superseded above, kept for the token-syntax reference)

A slide from the reference deck ("ACT 2 · THE DRAWING FOLLOWS THE DEAL") describes the same
feature built by someone else, and it **contradicts the optimistic read below**:

> **Persisted on the quote line** — Auto-captured PNG -> ContentVersion, with
> `Visual_Config_Summary__c` and JSON stamped on the line.
> **Embedded in the order form** — _"Native docgen can't place a dynamic image — a **docx
> post-processor** drops the drawing into the generated document."_
> **Rendered headlessly via MCP** — `render_quote_line_drawing` resolves the config from org data
> and renders, no UI required.

Three consequences:

1. **Gate 6's design is independently validated.** Their three artefacts map 1:1 onto ours
   (PNG -> ContentVersion, a summary field = our `Configured_SKU__c`, JSON on the line = our
   `Configuration_Payload__c`). Nothing to change.
2. **Their capture is AUTOMATIC, not a button.** Ours is a manual "Save Snapshot", which is what
   exposed the mid-session staleness problem. Making capture automatic is the intended shape.
3. **Gate 7 likely needs a DOCX POST-PROCESSOR, not just an `{{IMG_}}` token.** The Salesforce help
   docs _say_ image tokens accept a Content Document Id (quoted below, and that part still looks
   right on paper), but someone who actually shipped this says it does not work and they had to
   inject the image into the generated file afterwards. A `.docx` is a zip — the technique is
   already proven in this project, since the `Order_Form` template was unzipped and read this way
   (`word/document.xml`, no `word/media/`). Writing is the same mechanism in reverse: add the image
   to `word/media/`, reference it from `document.xml`, re-zip.
   **Treat the `{{IMG_}}` route as unproven until it renders a real image in this org.** Budget the
   post-processor as the likely path, and test the token route first only because it is cheap to
   disprove.
4. Bullet 3 is Gate 9's `get_config_image` (backlog S8.2) — a headless render is their answer to
   producing the drawing with no browser involved, which is also what removes any dependence on a
   rep having pressed a button.

### Gate 7 — RECON DONE 2026-09-04, and the gate is bigger than the backlog implies

**The capability we need is real and documented — that part is de-risked.** Salesforce's
server-side Document Generation supports image tokens, and its documented source value is exactly
what we already store:

> _"The `src` field accepts a Salesforce **Content Document ID** or file name."_
> — [Dynamic images, server-side](https://help.salesforce.com/s/articleView?id=ind.doc_gen_serverside_dynamic_images_one.htm&language=en_US&type=5)

`Configuration_Snapshot_Id__c` holds a **ContentDocumentId** (chosen at Gate 6 because it survives
supersede versions, not for this reason — it happens to be the value this engine wants). Token
syntax in the Word file is `{{IMG_<name>}}`; other types are `{{token}}`, `{{#token}}…{{/token}}`
(repeat), `{{#IF_token}}…{{/IF_token}}`, `{{HYP_…}}`, `{{RTB_…}}`
([token reference](https://help.salesforce.com/s/articleView?id=ind.doc_gen_tokens_in_microsoft_word_or_microsoft_powerpoint_documents.htm&language=en_US&type=5)).

**But document generation has NEVER run in this org, and the order template is not wired up.**
Confirmed live: `QuoteDocument`, `DocumentGenerationProcess` and `DocGenerationBatchProcess` all
have **zero** records. The stock `Order_Form_1` template (`UsageType =
Revenue_Lifecycle_Management`, `Type = MicrosoftWord`, `DocumentGenerationMechanism = ServerSide`,
`TokenMappingMethodType = OmniDataTransform`) is `Draft` and names two OmniStudio Data Mappers —
**`OrderExtract` and `OrderTransform` — that do not exist.** The org holds exactly two
`OmniDataTransform` records, both for billing/invoice, both `IsActive = false`.

Its Word file was pulled and unzipped for inspection (a `.docx` is a zip; `ContentVersion
068hg000001bpsn` -> `word/document.xml`). Tokens are plain text runs like
`{{OrderItem.Product2.Name}}`; there is no `word/media/` folder and no `w:sdt` content control, so
nothing in the template demonstrates image use yet. Its `TokenList` shows the per-line prefix
convention is `OrderItem:OrderItem.<field>`, so `OrderItem:OrderItem.Configured_SKU__c` should
merge as ordinary text once the pipeline runs at all.

**Consequence: Gate 7 is not "add a token to a working order form."** It is first standing up
RCA's document-generation pipeline in this org — authoring the `OrderExtract` and `OrderTransform`
Data Mappers, wiring image dimensions for the IMG token, activating the template — and none of
that is 3D-configurator work. It is generic RCA setup that happens to be a prerequisite. Budget it
separately, and note the Virtual Showroom (Gate 8) does **not** depend on any of it.

### Gate 8 — Virtual Showroom: S6.1 DONE 2026-09-04

**RENAMED FROM "DEAL ROOM" 2026-09-04, deliberately and permanently.** The backlog, TDD and
diagrams all call this feature the "Deal Room"; **that name is retired.** `DealRoom` is an actual
M&A software vendor (dealroom.net), which is real trademark exposure for an asset intended for
AgentExchange. The user caught this before the LWC or the Experience site existed, which is the
cheapest possible moment — the rename cost one deploy plus a destructive delete.

Naming convention, and it is deliberately split: the **display name is "Virtual Showroom"**
(descriptive and marketable), while **API names use a short `Showroom_` prefix** —
`Showroom_Token__c` (records auto-number `VST-…`), `ShowroomController`, `ShowroomLinkGenerator`,
`Configurator_Admin__c.Showroom_Base_URL__c` / `.Showroom_Link_Expiry_Days__c`, LWC `showroom`,
site path `/showroom`. When reading the backlog `.xlsx`, mentally map every "Deal Room" / `S6.x`
story onto these names; the story IDs are still valid, only the noun changed.

Sequenced ahead of Gate 7 at the user's direction ("Virtual Showroom first, then Gate 7"), because Gate 7
turned out to need generic doc-gen plumbing built first and the Virtual Showroom depends on none of it.

**Built and verified live:** `Showroom_Token__c` (all 9 fields per the Metadata Dictionary, Private
OWD, `Expiry_Must_Be_Future` validation rule) and `ShowroomLinkGenerator` (`@InvocableMethod`,
category "Virtual Showroom"). Confirmed: a 36-char cryptographically random GUID token, unique across
calls, correct URL assembly, and the validation rule blocking a past-dated expiry.

Design points:

- **The URL carries only the token, never a record Id.** A guest has no Salesforce identifier to
  probe with, and revoking a link is a field update rather than a sharing change.
- **The GUID comes from `Crypto.generateAesKey(128)`** — Apex has no native UUID type. Never swap
  this for `Math.random()` or anything timestamp-derived; a guessable token defeats the entire
  access model.
- **Base URL and expiry live on `Configurator_Admin__c`** (`Showroom_Base_URL__c`,
  `Showroom_Link_Expiry_Days__c`), not in code — the site domain differs in every org this asset
  is installed into. Unset base URL falls back to the org domain so a wrong link is visibly wrong
  rather than blank.
- `Quote__c` is **cascade-delete**: a token must never outlive the quote it grants access to.

**Two org traps hit here, both new:**

- A `Url`-type custom field **must not declare `<length>`** — the deploy fails with _"Can not
  specify 'length' for a CustomField of type Url"_.
- **`PermissionSet` XML requires each element type to be contiguous.** Interleaving a second
  `fieldPermissions` block after `objectPermissions` fails with _"Element fieldPermissions is
  duplicated at this location"_ — which sounds like a real duplicate and is actually an ordering
  complaint. Also `PermissionSet.description` is capped at **255 characters**.
- The FLS trap from Gate 6 **recurred exactly as documented** on this new object, with the same
  misleading _"No such column 'OTP_Required__c'"_ error. Note a universally-**required** custom
  field is implicitly visible and Salesforce **rejects** an explicit `fieldPermissions` entry for
  one — so only the optional fields belong in the permission set.

**ALLOWLIST SIGNED OFF 2026-09-04, and `ShowroomController` is built to exactly it.** Approved
disclosure: product name, `viewerConfigJson`, `Configuration_Payload__c`, component lines
(name/qty/unitPrice/lineTotal), grand total, currency, **the customer's own account name**, and
link state (expiry / otpRequired / alreadySigned). Explicitly **rejected**: sales rep identity,
and list-price-vs-net or discount percentages (so discounting behaviour is not inferable).

`ShowroomController` is **`without sharing` on purpose** — a guest cannot be granted Quote record
access without opening far more than one showroom needs. Authorisation is therefore (1) the
unguessable token, (2) an Active/expiry check on every request, and (3) the allowlist projection
itself. **The allowlist is load-bearing security, not formatting: adding a field to `ShowroomView`
publishes it to anyone holding the link.** The class header carries this warning too.

Verified live against the workstation quote: 7 lines matching the quote exactly, summing to the
grand total shown (2930), friendly failure text, and **a bad token returns the same message as an
expired one** — distinguishing them would tell a prober when they had found a real token.

**Known, accepted exposure:** `viewerConfigJson` carries `AttributeDefinition` / `AttributePicklistValue`
Ids (`0tj…`, `0v6…`), because the viewer keys attribute styling by them. They are product metadata,
carry no customer data, and are useless without authentication — but they ARE org record Ids, so
the "no record Ids" rule has this one documented exception. Removing them would break
attribute-driven rendering in the showroom.

Two test tokens exist on quote `0Q0hg0000007Pg1CAE` from the verification run. That quote has no
Account, so `accountName` reads null there — not a bug.

**S6.2 BUILT 2026-09-04 — site, component and read-only viewer all deployed.**

The LWR site exists: Network **"Virtual Showroom"**, public path **`showroom`**, guest user
`005hg00000366AfAAI`, currently `UnderConstruction` (unpublished). Note the browser shows
`showroomvforcesite` while administering it — that is the admin console path, **not** the public
one; Salesforce creates two `Site` rows per Experience site and `Virtual_Showroom1` carries the
real `showroom` prefix. `Configurator_Admin__c.Showroom_Base_URL__c` is set to
`https://ipt-dev-ed.develop.my.site.com`, and generated links are confirmed correct.

**`product3dViewer` gained a genuine read-only mode** (backlog S2.6) rather than the showroom
re-implementing rendering — three new properties, every existing path untouched:

- `readOnly` — suppresses the bridge entirely, skips the message-channel subscribe (a guest
  context has no channel; subscribing there throws rather than staying quiet), hides Save Snapshot
  and the Arrange controls, and makes `toggleOption` a no-op. **With no bridge constructed there is
  no code path from the guest page to a write at all**, whatever is synthesised in the browser.
- `presetConfigJson` — the host supplies the viewer config, so the guest never needs
  `ProductConfigProvider` opened up.
- `presetSelectionJson` — the saved `Configuration_Payload__c`.

`stateFromPresetSelection()` rebuilds exactly the shape the bridge would have returned, so
read-only rendering runs through the **same `parseInstance` path** as a live session rather than a
second divergent one (invariant 5).

**Attributes needed a translation, and this is the subtle bit.** The payload stores the portable
`AttributeDefinition.Code`; the viewer keys styling by AttributeDefinition **Id**; and there is no
Code in the viewer config to join on. The `AttributePicklistValue` Id is in **both**, so the match
is made through that. Verified live against the workstation configuration: 6 of 6 components
resolve to viewer options, and `WS_CHAIR_STYLE = Visitor Chair` (`0v6hg00000054B6AAI`) matches, so
the showroom renders the customer's actual chair variant rather than a default. A Checkbox
attribute (`WS_CABLE_MANAGEMENT`) has no picklist Id and is correctly ignored — checkbox
attributes drive no styling. **If styling ever needs to work for non-picklist attributes, the fix
is to emit the Code into the viewer config (and update `viewer-config.schema.json`, which is
`additionalProperties: false`), not to guess at Ids.**

`Showroom_Guest` permission set grants the guest user **only** `ShowroomController` execution — no
object or field permissions at all, deliberately, since the controller is `without sharing` and
does its own reads. Granting none means a mistake there cannot widen exposure past the allowlist.
Already assigned to `005hg00000366AfAAI`.

**S6.2 CONFIRMED WORKING END TO END 2026-09-04.** A guest with no Salesforce session opens the
link and sees the configured workstation in 3D — desk, monitor, keyboard, lamp, plant, drawers and
the **Visitor Chair** (proving the attribute-driven model swap survives the whole round trip) —
plus all 7 priced lines and the correct total. Verified in an incognito window.

Two traps cost three wrong diagnoses between them. Both will recur on any guest-facing work:

- **LWR BUNDLES COMPONENT JS AT PUBLISH TIME. Deploying an LWC does NOT update a published site.**
  This is the big one. Apex changes take effect immediately (server-side), so
  `ProductConfigProvider` fixes appeared instantly — while two consecutive, _correct_ asset-path
  fixes appeared to do nothing, because the site kept serving the `main.js` built at the last
  Publish. **The tell is a byte-identical console/network output after a deploy: that means your
  code is not running, NOT that the fix is wrong.** Do not write a second fix until a changed
  `main.js?attr=<hash>` proves the first one actually shipped. Republish after every LWC change.
- **Experience Cloud serves static resources from `<sitePrefix>/sfsites/c/resource/<name>`, and
  answers the bare `/resource/<name>` with 503 — not 404.** That status reads as "permission
  denied", which sent the diagnosis to guest object access and then to static-resource
  `CacheControl` (both were fine — every resource is already `Public`). It is purely a wrong path.
  **Deriving the prefix from the `THREEJS` import is specifically wrong under LWR**, where that
  resolves to `/<site>/webruntime/org-asset/<hash>/resource/<token>/threejs` — reusing its prefix
  builds a hashed path valid only for that one resource, which then 404s.

`assetUrlCandidates()` therefore returns an ordered list rather than one answer, and `loadGlb()`
tries each until one loads: the `/sfsites/c/` form first when `readOnly`, the bare path first
otherwise (so the internal configurator makes no extra failing request). A few 404s in a guest
console before each model appears are expected. Only when **every** candidate fails does the
placeholder cube appear — so a placeholder now means a genuinely missing asset, not a path
problem. That ordering also lets the asset survive an org whose scheme differs again, which
matters for something meant to be installed elsewhere.

Also fixed: the viewer called `ProductConfigProvider.isPlacementModeEnabled` on load, which a
guest cannot access, producing a **400 in the customer's browser console**. Skipped entirely when
`readOnly` — it only gates the admin Arrange button, which is hidden there anyway.

**The Quote quick action is `Quote.Create_Showroom`, label "Create Showroom" — renamed 2026-09-05**
from `Generate_Showroom_Link` / "Generate Showroom Link", which was far too long for a button. The
name deliberately mirrors the standard **Create PDF** action sitting next to it on the same record:
a rep scanning the button row reads verb + noun, and consistency with the neighbour beats
precision about the fact that the action reuses an existing link rather than always minting one.

A quick action **cannot be renamed in place** — this is create-new + delete-old, and the old one
must not be on any page layout when it is deleted or the delete fails. **Re-add "Create Showroom"
to the Quote page layout after deploying to any org.** Modal height is 560 (up from 420) so the
link, the acceptance and the link list fit without the panel scrolling.

**A LINK IS REUSED, NOT REMINTED — `showroomLinkAction` 2026-09-04.** The first build minted a new
token on every click of Generate, so a rep who pressed it twice silently invalidated the URL they
had already emailed. `ShowroomLinkGenerator.generateLink(quoteId, otpRequired, forceNew)` now
returns the quote's existing **active, unexpired** token unless `forceNew` is set, and the button
reads **"Get Link"**, changing to **"Create New Link"** once one exists — so reminting is a
deliberate act with a name that says what it does, rather than the default outcome of clicking
twice. **Keep this property in any future link UI**: a shareable URL that a rep has already sent is
live customer-facing state, and quietly rotating it breaks a link in someone's inbox with no signal
to either party.

**MULTI-BUNDLE FIX 2026-09-04 — the showroom shows EVERY configured product, and the old behaviour
was showing the customer the wrong money.** Found by the user asking the same question that exposed
the quote-PDF bug: what happens with two configured bundles on one quote? `populateConfiguration`
found the first top-level line with children and `break`ed, then built the order summary from lines
whose parent was _that_ root and summed `grandTotal` from those rows only. So a quote with two
configured Workstations showed one model, one bundle's lines, and **a total lower than the
customer's actual order**. Worse than the PDF version, which at least still listed every line.

Proven on quote `0Q0hg0000007Pg1CAE`, which already carried two: it would have displayed **2885
against a real 5815**. Now 2 products, 13 lines, 2 bundle rows, `grandTotal` 5815 — equal both to
the rows on screen and to the quote's own line sum.

Shape change: `ShowroomView`'s single `productName` / `productCode` / `viewerConfigJson` /
`configurationPayload` / `highlights` are replaced by `List<ConfiguredProduct> products`, and
`ShowroomLine` gained `isBundle` (with several bundles, "the first row" is no longer the same thing
as "a bundle", so the page can no longer infer it from the index). The allowlist is otherwise
unchanged — same fields, more rows of them, all from the customer's own quote. Lines belonging to
no configured bundle are still excluded, exactly as before.

`getViewerConfigForProduct` and the product-code lookup are cached by `Product2Id`, because the
ordinary multi-bundle case is the SAME product twice — configured differently, so the payload is
still derived per line. Without that, each extra bundle multiplied the SOQL count.

The page captions a repeated product `1 of 2` / `2 of 2` and only where the name actually repeats,
matching the quote PDF's rule — two blocks both headed "Workstation Desk 1600" tell a customer
nothing about which is which.

**This needs an Experience site republish to reach customers** (the LWR trap below): the Apex took
effect immediately, the `showroom` LWC did not.

**S6.5 (OTP) AND S7.2 (REVOCATION) BUILT AND VERIFIED LIVE 2026-09-04.**

**S6.5 — the passcode gate.** `ShowroomOtpService` (crypto/send/verify) + three entry points on
`ShowroomController` (`getShowroom(token, grant)`, `requestPasscode`, `verifyPasscode`) + a code
form in the `showroom` LWC + the OTP toggle restored to `showroomLinkAction`.

Six new fields on `Showroom_Token__c`: `Recipient_Email__c`, `OTP_Expires_At__c`,
`OTP_Attempts__c`, `OTP_Sent_Count__c`, `OTP_Grant_Hash__c`, `OTP_Grant_Expires_At__c`
(`OTP_Hash__c` already existed). All added to `Configurator_User` — a metadata field deploy grants
no FLS, as ever.

Five properties carry the whole guarantee; breaking any one silently reduces this to decoration:

1. **The destination is never client-supplied.** It is fixed on the token by the rep at generation
   and frozen there. A guest who could name the address would mail themselves the code.
   `generate()` **refuses to mint** an OTP link with no recipient — caught while the rep can still
   supply one, rather than by the customer discovering a dead link.
2. **Plaintext is never stored or returned** — only `SHA-256(token + ':' + secret)`, salted with
   the token itself so two links never share a digest for the same code.
3. **Guesses capped at 5**, then the code is burned outright (hash nulled, not just a counter left
   guarding a live hash). Six digits is a million combinations; without this it is scriptable.
4. **Sends capped at 10**, so a public URL is not a mail cannon and codes cannot be cycled forever.
5. **No quote data crosses the wire before verification.** `getShowroom` returns `otpChallenge` and
   a masked hint and nothing else — verified live: `products=0 lines=0 total=0 quoteNumber=null
account=null`.

A correct code is **consumed**, and success returns the grant _and_ the populated view together so
there is no second round trip. The grant is a separate 128-bit secret, hashed the same way, valid
2h, held in **`sessionStorage`** (dies with the tab — it is a credential, and a shared computer
must not carry it into someone else's visit). The masked hint masks the **domain** too
(`a•••@g•••.com`): showing it whole would tell whoever holds a leaked link which company the quote
belongs to, which is exactly the audience the gate exists to exclude.

**GUEST WRITES — this is NOT the "widen guest access" stop-and-ask case, and the distinction is
exact.** The passcode methods do DML on `Showroom_Token__c`. That works because **Apex runs in
system mode**, not because the guest was granted anything: `Showroom_Guest` still grants
`ShowroomController` and _nothing else_, unchanged by this work (`ShowroomOtpService` needs no
entry — class access is checked on the entry point, not on what it calls). The writes touch only
the token's own auth fields; no customer or business data is written by a guest anywhere. Writing
to **Quote**, which S6.4 e-signature needs, is the different proposition the platform-event pattern
is for. Do not add an `objectPermissions` block to `Showroom_Guest`.

**LINK REUSE MUST NEVER OVERRIDE A PROTECTION CHOICE — found live 2026-09-04, first click.** The
rep ticked the passcode toggle, pressed the button, and got back the quote's **existing
unprotected** link, card cheerfully reading "Anyone with this link can open it". Reuse-by-default
(built at S6.1 so a rep could not accidentally invalidate a URL they had already emailed) silently
discarded a security decision and reported success — precisely the failure the checkbox was
withheld for until the gate existed, reintroduced by a _convenience_ feature rather than by the
gate. `activeLinkFor(quoteId, wantsOtp, wantedRecipient)` now reuses only a link whose protection
**matches what was asked for**, and treats a different recipient as a different link. Verified:
asking protected while an open link exists mints a new one; asking twice with the same settings
reuses. **Generalise this — any "reuse the existing thing" shortcut must compare the security
properties, not just the subject.**

**THE PANEL SHOWS THE LINK ON OPEN — `getExistingLink`, 2026-09-04.** It used to open on a pitch
for the feature ("Share this build in 3D") and make the rep press **Get Link** to reveal a URL that
already existed, with the settings and the link list feeling like two separate pages. The obstacle
was real: `generateLink` **mints** when nothing matches, so calling it on open would create a token
every time somebody merely looked at the panel. `getExistingLink(quoteId)` is the read-only
lookup — verified live that three consecutive calls leave the token count at 3. The panel opens
straight onto the URL, a `Valid until` badge and protection note beneath it, then a right-aligned
row of **Copy** (brand) and **Create a different link** (neutral). That second button hides while
its own form is open, so there is one way in rather than two. The form is a bordered card on
`#fafaf9` with an uppercase title and its own divider + Cancel/Create row — as loose controls
between the link and the list it read as scattered. The empty state appears only once the lookup
confirms there is genuinely nothing. **`activeLinkFor` takes a nullable `wantsOtp`** where null
means "whatever exists" — note a null `Boolean` in an Apex `if` or `&&` throws, so both comparisons
are explicit (`!= null`, `== true`).

**Loading is driven by the `recordId` SETTER, not `connectedCallback`** — the panel showed its empty
state on a quote that plainly had a live link, because a component cannot assume a
framework-supplied property has arrived by first render (the same trap as the flow's Data Manager
outputs). A failed load now sets `errorMessage` rather than falling through to the empty state:
those two were pixel-identical, so a broken read looked exactly like a normal first visit and left
nothing on screen to diagnose from.

**UI LESSON, learned the hard way over three rounds: when the user reports a BEHAVIOUR problem, fix
only the behaviour.** A click-count fix was bundled with an unrequested restyle, which regressed the
design and was caught only by the user ("you also messed up the design"). Nothing here can see
rendered output, so a clean deploy is no evidence at all about appearance — never claim a visual
change works, say it is deployed and ask. Also: **`::part()` cannot reach inside a base Lightning
component** (`lightning-button` keeps its `<button>` in its own shadow root), so such a rule matches
nothing and fails silently; render a plain `<button class="slds-button slds-button_brand">` when the
element's width or appearance has to be controlled.

The passcode field is deliberately **not** `required` and the button is never disabled for a blank
one: the quote's own contact email is a legitimate fallback and only the server knows whether one
exists, so it answers with a message naming the problem rather than presenting a dead button that
explains nothing.

Two smaller UI bugs from the same screenshot: the toggle was rendered under `if:false={hasLink}`,
so it **vanished once a link existed** — a rep could not change the setting at all, and the reuse
bug above was invisible as a result (it now always shows, headed "Settings for a new link"); and
links minted with `OTP_Required__c` before `Recipient_Email__c` existed printed **"Passcode to
undefined"**, so `describeProtection()` falls back to "Passcode required" when there is no
recipient to name. The list is also capped at 5 rows, live first, with an "N older links not shown"
note — an unbounded list in a modal pushes the buttons below the fold.

**S7.2 — revocation.** `ShowroomLinkGenerator.listLinks(quoteId)` / `revokeLink(tokenId)` /
`deleteLink(tokenId)`, surfaced as a "Links for this quote" list with per-row Revoke and, once a
link is dead, a delete icon. **Deleting is deliberately a two-step: revoke, then delete.**
`deleteLink` refuses a live link, because removing one would be an _invisible revocation_ — the URL
stops working with no record it existed or who withdrew it. `Signed` is never deletable at all; it
is the evidence of what the customer accepted. (`Configurator_User` grants `allowDelete` for this;
the Apex guard, not the permission, is what protects a live link.)

Revoking is a status change, never a delete (the record is the audit trail), and it wipes any live passcode/grant
material so a grant already in a browser cannot outlive it — confirmed live: after revoke, a
_valid_ grant is refused. `Signed` is protected from revocation (terminal record of what the
customer accepted). The token itself is deliberately **absent** from the list — a list of live
tokens on screen is a list of live credentials.

**NO SCHEDULED JOB — the user rejected one and was right.** A `ShowroomLinkExpiryJob` was written
and deleted the same hour. Expiry needs no write at all: `ShowroomController` checks `Expiry__c` on
**every** request, so a link dies on its date whether or not any job ran, and `listLinks` already
computes the effective state at read time. The only thing left was the stored picklist lying to
reports, which a **formula field** fixes for free — `Link_State__c` = `Status__c` folded with the
date. Always right, nothing to schedule or monitor. `Status__c = 'Expired'` is now legacy and
nothing sets it; **read `Link_State__c`, not `Status__c`,** to know whether a link opens.
Generalise this: before adding a scheduled job, check whether the value can simply be _derived_ at
read time — a job that only makes a stored field agree with a computation is a formula field.

Verified live end to end on quote `0Q0hg0000007Pg1CAE` (10 checks): mint → challenge with zero
leakage → forged grant rejected → real email sent (`sent=true`, 64-char hash, +10min expiry) →
wrong code burns an attempt → correct code unlocks 3 products / 17 lines / 8240.00 → **replay of
the same code fails** → grant reopens without a new code → revoke closes it even with a valid grant
→ list and formula field correct. (The success path was tested by stamping a _known_ code's hash
onto the record, since the emailed code cannot be read back — the hash is one-way by design.)

**THE PASSCODE EMAIL NEEDS AN ORG-WIDE EMAIL ADDRESS, AND WITHOUT ONE IT FAILS INVISIBLY —
confirmed live 2026-09-04. This is a Setup task, NOT a code fix, and NOT the platform-event
pattern.** First live guest run: the page said "We sent a 6-digit code", `isSuccess()` was true, the
send was counted against the org's daily cap — and nothing arrived.

Cause: with no `OrgWideEmailAddress` in the org, Apex sends as the **running user**, which on the
showroom is the site guest, whose address is
`virtual_showroom@00dhg0000040hpxeam.org.force.com`. No real mail domain will authenticate a
`.org.force.com` sender (no SPF/DKIM alignment), so the recipient's filter drops it. Salesforce is
not lying when it reports success — it did relay the message; it just never survived the far end.

**Fix: Setup → Email → Organization-Wide Addresses → Add, using a real monitored address, verify
it, and tick "Allow All Profiles"** (that checkbox is what makes it usable by the guest user).
`ShowroomOtpService.deliver()` picks one up automatically and requires
`IsAllowAllProfiles = TRUE AND IsVerified = TRUE` — an _unverified_ address fails the whole call,
so it is worse than none. When none is found the class logs a loud ERROR naming the running user,
because that log line is otherwise the only trace of why a customer never got a code.

**Do NOT reach for the platform-event-to-admin-subscriber pattern here.** It was the obvious
suspicion (guest users being restricted) and it is wrong: guest email _sending_ works fine, the
`From` address is the problem, and routing the send through a system-context subscriber would still
send from a no-reply identity unless an org-wide address existed anyway. That pattern remains the
right answer for S6.4's **write to Quote**, which is a different problem.

**Also found: this Developer Edition org's daily Apex email cap is 15** (`System.OrgLimits`
`SingleEmail`). Fifteen passcode requests a day, org-wide, shared with every other Apex email. Fine
for a demo, worth stating to a prospect, and a real constraint to design around in production.
Check it with `System.OrgLimits.getMap().get('SingleEmail')`, which reports used and limit.

### S6.4 e-signature — BUILT AND VERIFIED LIVE 2026-09-04

A customer accepts the quote from the showroom: full name, work email, a drawn signature, an
explicit agreement checkbox. `signaturePad` (a reusable, org-unaware canvas component),
`ShowroomController.submitSignature`, `ShowroomSignatureService`, `Showroom_Token__c.Signer_Email__c`.

Verified live, all eight checks: signature accepted → token `Signed` with name, email and a **real
captured IP** → `Quote.Status = 'Accepted'` → signature filed as a ContentVersion on the Quote →
signing twice refused → **a signed link still opens** and shows the confirmation → a passcode link
cannot be signed without passing the gate → a revoked link cannot be signed.

**THREE WAYS TO SIGN — draw, upload, or paste (2026-09-04).** Drawing with a mouse produces a poor
signature, so `signaturePad` also takes an image file (Upload button) or an image pasted from the
clipboard. **The imported image is drawn ONTO the canvas and re-exported as PNG**, never passed
through as its own file — so a 4MB phone photo of a signed sheet and a mouse scribble produce an
identical shape of payload, and Clear, `isEmpty`, `submitSignature` and `ShowroomSignatureService`
are unchanged and unaware of which was used. **No server change was needed for this at all.**
The paste handler is document-level (so "just paste" works without hunting for focus) but reacts
**only to image clipboard items**, leaving text pasted into the name/email fields untouched.

**A SIGNED LINK STAYS VIEWABLE — deliberate change to `linkUnavailableReason`.** Locking a customer
out of the quote the instant they accept it is hostile; they should be able to reread what they
agreed to. It stays token-gated, still expires, and `submitSignature` refuses a second signature, so
nothing is weakened. `Signed` is now a viewable status alongside `Active`.

**THE PLATFORM EVENT DESIGN WAS BUILT AND ABANDONED — PLATFORM EVENTS DO NOT DELIVER IN THIS ORG.**
This file previously recorded the prior art's pattern (guest publishes `Showroom_Signature__e`, an
admin-context trigger performs the write) as settled and non-obvious. It was implemented in full —
event, six fields, `ShowroomSignatureTrigger`, guest Create permission — and it does not work here.
Evidence, because this is worth never re-deriving:

| Check                                                                          | Result                                                                                         |
| ------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------- |
| `ShowroomSignatureService` called directly                                     | Works — token Signed, quote Accepted, file stored                                              |
| `EventBus.publish()`                                                           | `isSuccess() == true`, every time                                                              |
| `EventBusSubscriber`                                                           | `Status=Running`, `Retries=0`, `LastError=null` — **`Position` frozen at 206 across 5 events** |
| `DailyDeliveredPlatformEvents`                                                 | **0** of 10000 (publishing counted, delivery never happened)                                   |
| Debug trace on the Automated Process user                                      | **No ApexLog produced at all** — the trigger never executes                                    |
| `HighVolume` vs `StandardVolume`, `PublishAfterCommit` vs `PublishImmediately` | Identical failure on all four combinations                                                     |

Not slow delivery either — the first event never landed after 12 minutes. The event, its fields, the
trigger and the guest permission were **deleted**, not left as scaffolding that silently does
nothing. If a future org needs the isolation, the pattern is recoverable from git history; test that
delivery works there before building on it.

**Consequence: `ShowroomSignatureService` now runs in the GUEST's own transaction**, and its class
comment carries the full reasoning for why that is safe. In short: the link is re-read from the
database and re-validated (Active, unexpired, unsigned); **the Quote written is the one the token
points to and is never chosen by the caller**; the only writes are the token's own signing fields,
`Status='Accepted'` on that one quote, and a signature file. Name, email and drawing are recorded
verbatim as evidence and never used to make a decision. `Showroom_Guest` is therefore **still** one
Apex class and nothing else — no object or field permission of any kind. If this ever needs to write
beyond that list, revisit whether a system-context boundary must come back.

`Quote.Status` in this org includes **Accepted**, which is what a signature sets.

### `showroomLinkAction` redesign, unmasked recipient, and configuration-drift detection — 2026-09-05

The rep-facing Create Showroom panel was rebuilt to a user-supplied mockup (header always visible,
signed card redesigned, the re-acceptance toggle replaced by two named-outcome radio cards, a
self-built passcode switch, link-list rows as bordered cards) and given two behavioural fixes plus
one new feature, all deployed and Apex-tested live in `RCA_ORG`.

**The panel now collapses to just the link after minting one.** `justGenerated` hides the
acceptance card, the link list and the "create a new link" button the moment `handleGenerate`
succeeds — the rep has exactly one job left (send the URL) and everything else is state they just
finished acting on. All three sections come back on the next open, since the component remounts.

**The passcode recipient is no longer masked on the rep's own panel.** It was copied from the
guest-facing masking pattern, which protects a leaked link from revealing a customer's domain —
irrelevant here, since `Showroom_Guest` grants only `ShowroomController` and never
`ShowroomLinkGenerator`, and the address is one the rep typed on that very panel. Masking it only
stopped them checking their own typo. `Result.maskedRecipient` / `LinkSummary.maskedRecipient`
were renamed to `recipientEmail` and carry the value in full;
`ShowroomOtpService.maskEmail` — the guest-facing mask — is untouched.

**The two customer-facing dead-end pages were merged into one generic message and then split back
apart, correctly this time.** "This link isn't available" covered both a closed/expired/revoked
link (a genuine dead end) and a quote with nothing configured on it yet (a link that will start
working on its own, once the rep finishes building the product) — identical wording for two
situations that call for opposite reactions from a customer. `ShowroomView.unavailableCode`
(`EXPIRED`, `EXPIRED_OR_GONE`, `NOT_CONFIGURED`) is a new field the page branches on instead of the
message text, so a future copy edit in Apex can never silently change which screen a customer
sees. Each now gets its own headline, its own inline-SVG illustration, and a hint naming what to
do next — "keep this link, it will work once the rep finishes" for the not-yet-configured case,
"ask your sales contact for a new link" for the dead one. The `EXPIRED` vs `EXPIRED_OR_GONE` split
deliberately preserves the existing anti-enumeration behaviour: a missing token and a revoked one
still produce the identical code and wording, so probing tokens learns nothing.

**New: a signed quote that is later edited is now DETECTED and surfaced to both sides — story not
in the original backlog, added at the user's request.** The mechanism is a fingerprint, not a
timestamp comparison — `LastModifiedDate` was considered and rejected because RCA's own processes
and unrelated field edits touch these records constantly, which would cry wolf on changes no
customer would recognise as a change. `ConfigurationSnapshotService.configurationFingerprint(quoteId)`
hashes (SHA-256) only what the showroom actually shows a customer: each line's product, quantity,
unit price, total price, parent relationship, and — for a configured bundle's root line — its full
`describeConfiguration().payload` (so a component or attribute swap is caught, not just a price
change). Everything else on the quote is free to change without tripping it.

`ShowroomSignatureService.record()` stamps this fingerprint onto the token's new
`Signed_Configuration_Hash__c` field (Text 64, added to `Configurator_User`'s FLS in the same
deploy — the recurring trap this file already documents) at the moment of signing, in the same
transaction as the signature. Every later read (`ShowroomController.applyConfigurationDrift`)
recomputes the fingerprint against the quote as it stands now and compares. Three deliberate
restraints:

1. **Silent, never "changed", when there is nothing to compare against** — a link signed before
   this field existed carries no stored fingerprint, and "cannot tell" must never be reported as
   "changed": an unfounded warning on a customer's own acceptance is worse than none.
2. **Never shown to someone who just signed in this session** (`!this.justSigned` in
   `showroom.js`) — the page's own state shifts a moment after Accept & Sign succeeds, and telling
   them their brand-new signature is already stale would be alarming and wrong.
3. **Never auto-selects "Request a new signature."** The panel recommends it (a note under the now
   amber-tinted acceptance card: _"create a new link and choose Request a new signature"_) but the
   rep still has to choose it — flipping the quote back to Presented is consequential enough that
   it stays a deliberate act, matching the existing posture on link reuse elsewhere in this file.

Surfaced on both ends of the same fact: the customer gets an amber banner directly under the
showroom header, above the model and the prices ("This quote has changed since you accepted it,"
naming the date they signed), and the rep's acceptance card in `showroomLinkAction` turns from
green to amber with an explicit warning line — green would say the deal is settled, which is
exactly what must not be believed at that point.

**Fixed a real pre-existing gap while wiring this up**: `verifyPasscode` built its own
`ShowroomView` and checked `link.Signed_At__c != null` — THIS token only — rather than going
through `applySignedState`'s quote-wide lookup. Signed-ness belongs to the quote, not to any one
link (a quote can have several), and this only mattered on the newer passcode-verify path;
`getShowroom`'s normal load was always correct. Consequence was a bad dead end, not a data risk —
`submitSignature` independently re-checks quote-wide signed state before writing and
`ShowroomSignatureService` re-validates again, so a second signature could never actually persist —
but a customer on a passcode-protected second link to an already-signed quote would draw a
signature, press Accept, and be told "This quote has already been signed" with no visible reason
why. `verifyPasscode` now calls `applySignedState(view, link)`, the same helper `getShowroom` uses,
so there is one implementation of "is this quote signed" rather than two that could drift — and it
is also what makes the drift banner work on the passcode path, since only that helper populates
`signedConfigurationHash`.

**FALSE-POSITIVE BUG FOUND AND FIXED THE SAME DAY: the fingerprint embedded a live timestamp and
never actually matched itself.** The user reported the drift banner firing on a real quote they had
not touched. Root cause, found by pulling the signed token's stored hash and recomputing against
the live quote rather than guessing: `configurationFingerprint` built each root line's
"configuration" component by reusing `describeConfiguration().payload` verbatim — the same payload
`ConfigurationSnapshotService` stamps into `Configuration_Payload__c`, which **deliberately**
carries a `capturedAt: Datetime.now()` field, because that method's actual job elsewhere is to
record when a snapshot was taken. Baked into a hash, that field guarantees the fingerprint differs
on every single call except by the luck of two reads landing in the same second — so the banner was
never comparing "then vs. now," it was comparing "this instant vs. the previous instant," and would
have fired on every quote, changed or not.

Fixed by threading an `includeCapturedAt` flag through `describeConfiguration`/`buildPayload`
rather than hand-rolling a second serializer: `configurationFingerprint` now calls
`describeConfiguration(line, false)`, so the hash depends only on product/quantity/price/component/
attribute substance and never on when it was read. `currentPayload()` and `saveConfiguration()` —
the snapshot/document paths that actually want a capture timestamp — are unchanged.

**The one already-signed token in the org had its stored `Signed_Configuration_Hash__c` repaired**
(recomputed with the fixed method and re-stamped, that field only) — its original value was
produced by the buggy code at sign time and could never have matched again regardless of whether
the quote changed.

Verified live in `RCA_ORG`, read-only except for that one repair and one savepoint-wrapped mutation
test (always rolled back): the fixed fingerprint is stable across three consecutive calls on the
same quote, stable across repeated reads generally, distinct across four different real quotes,
moves when a line's quantity changes, and returns to its original value once the change is
reverted. 66 Apex tests pass (`ShowroomControllerTest`, `ShowroomLinkGeneratorTest`,
`ShowroomOtpServiceTest`, `ProductConfigProviderTest`).

**Also fixed**: the drift banner sat flush against the "Your configured product" heading below it —
`.showroom__changed` carried top margin only, and `.showroom__section` below it carries only
`margin-bottom`, so nothing separated the two. Bottom margin added to the banner.

**Needs an Experience site republish** — none of the customer-facing `showroom` LWC changes
(unavailable-state redesign, the drift banner) reach real customers until then; the rep-facing
`showroomLinkAction` and all Apex took effect immediately.

**Remaining in Gate 8**: **S6.3 AR** only (needs a USDZ per model alongside the GLB for iOS Quick
Look; Android uses the GLB via Scene Viewer).

Target org for all development and testing: **`RCA_ORG`** (`aadhar@ipt.com`).

| #   | Gate                                                                          | Done when                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| --- | ----------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0   | ~~Org recon~~ **DONE**                                                        | Managed configurator flow exists; Product Configuration Flow(s) + Assignment tabs present; LWS on/off known; quote-line API name confirmed; a configurable bundle product exists — all confirmed, see `docs/org-recon.md`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| 1   | ~~Seam spike~~ **PASSED 2026-08-18**                                          | A hello-world `lightning__FlowScreen` LWC renders _inside_ the native configurator via the cloned flow, and logs the configurator context (transactionId, transactionLineId, contextId). Confirmed live — see `docs/spike-extension-point.md`. One low-risk item deferred to Gate 2: confirm native option selection/pricing is unaffected by the injected component under an actual selection.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| 2   | ~~Bridge spike~~ **FULLY PASSED — pricing item closed at Gate 5, 2026-08-18** | Same LWC calls `configure` (the working equivalent of `get-instance` in this org), renders the option tree as plain text, and a checkbox drives `add-nodes` / `delete-nodes`. **An invalid combination returns a rule violation from the server** — confirmed live, exact message. **Pricing was the one deferred item and is now resolved**: the org's pricing-procedure bug only ever fired on _node mutation_, and the Gate 5 architecture stopped mutating nodes entirely (selections are persisted as quote lines; `configure` is read-only). Confirmed live with `executePricing: true` — `success: true`, `errors: []`, correct `TotalAmount` 4896 over four lines. The underlying procedure bug is circumvented, not fixed; it would return if anything ever sends `addedNodes`/`deletedNodes` again.                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| 3   | ~~Three.js spike (parallel)~~ **PASSED 2026-08-18**                           | A GLB renders and orbits in a plain LWC on a Lightning page, loaded from the `threejs` static resource. Confirmed live — see `docs/spike-threejs.md`. Rendered on a dedicated Lightning App Page via the throwaway `threeJsViewerSpike` component; three.js r128 UMD, GLTFLoader, and OrbitControls all load in order and run correctly under Lightning Web Security (`lockerServiceNext = true`) in `RCA_ORG` — correct GLB shading, drag-to-rotate and scroll-to-zoom both confirmed interactively. No deferred items.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| 4   | ~~Metadata model~~ **PASSED 2026-08-18**                                      | `Configurator_Asset__mdt` + `ProductConfigProvider` return schema-valid viewer-config JSON. Hardcoded JSON from step 3 is deleted. Confirmed live: `getViewerConfig('Sample_Tower')`'s real returned JSON and the unknown-family empty-but-valid JSON were both independently validated against `docs/viewer-config.schema.json` (not just Apex-side assertions). Apex coverage 100% (79/79 lines), all 6 tests pass. Only S1.1+S1.2 scope (one slot-mode family) — S1.3 (a second, attach-mode family proving metadata-only onboarding) is deliberately deferred, not required by this gate's own done-criteria.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| 5   | ~~Join~~ **PASSED 2026-08-18**                                                | Viewer inside the configurator, selections routed through `configuratorBridge`, scene rebuilt from authoritative state. `product3dViewer` + `configuratorBridge`'s finalized `getState()`/`applySelection()`/`onExternalChange()` interface (`MockBridge` + `RcaBridge`) are built, tested (40 Jest tests, 10 Apex tests, 117/118 lines covered), and deployed to `RCA_ORG`. Real `Product2` catalog data for the rack now exists and `FRAME-TWR` is flow-assigned (see "The rack's Product2 catalog data" below) — previously the flow was only assigned to Laptop Basic Bundle/Keyboard, so click-to-select would have failed clean but never actually round-tripped through RCA. **Still needed to call this Passed**: add `product3dViewer` to `X3D_Configurator_Product_Config_Clone`'s screen in Flow Builder (remove `configuratorBridgeSpike` from it in the same edit — see "Known traps" for why it can't be deleted from the org first), then click through a real Configure session on `FRAME-TWR` and confirm click-to-cycle actually adds/removes lines through RCA, not just renders. `docs/api-contracts.md` documents the full contract, including what's confirmed vs. still unverified live (the `ProductCode` correlation field, native-panel refresh timing). |
| 5.5 | Attribute-type steps                                                          | See "Gate 5.5" done-criteria above — real RCA Product Attributes (picklist/radio) alongside existing option checkboxes                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| 6   | Quote line                                                                    | `Configured_SKU__c`, `Configuration_Payload__c`, `Configuration_Snapshot_Id__c` populated on save; snapshot linked as ContentVersion; reopening restores the exact configuration                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| 7   | ~~Document gen~~ **PASSED 2026-09-04**                                        | Snapshot image renders in a customer-facing document. Achieved via the org's **classic Quote Template** + `Quote.Saved_Configuration__c` (rich text holding an `<img>`), _not_ via RCA Document Generation — that route generates fine from Apex but silently blanks `{{IMG_}}` tokens (proven by unzipping the output DOCX). Confirmed live: Create PDF produces the branded quote with the configured 3D model drawn in. Remaining is template cosmetics only.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| —   | **Phase 1 demo-ready — REACHED 2026-09-04**                                   | configure → quote line → quote PDF with the 3D image                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| 8   | ~~Virtual Showroom~~ **ALL BUT PASSED 2026-09-05**                            | Allowlist designed first, as required, and signed off. S6.1 link minting, S6.2 guest page, S6.5 passcode gate, S7.2 revocation and S6.4 e-signature are all built and verified live: a guest opens a link with no login, enters a passcode emailed to an address the REP fixed, sees the configured product in 3D with its priced components, and accepts by drawing / uploading / pasting a signature — which flips the Quote to Accepted and files the signature against it. **Only S6.3 (AR) remains**, needing a USDZ per model for iOS.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| 9   | MCP layer                                                                     | Phase 3, optional. Depends on stable Apex REST.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |

Steps 2 and 3 are independent — keep them that way. Debugging Business API auth and
Lightning Web Security module loading simultaneously will burn a week.

---

## Packaging — started 2026-09-08, an installable unlocked version exists

Asked for by the user's lead: _"ab isko package kaise karna hai? And iski documentation also"_,
plus **"package mei mat rakh"** about the real customer product (`Avalo_ACSE`) — that family goes
into the documentation as a case study, not into the shipped package. A follow-up narrowed the
brief further: **park the product question entirely for now and package the engine alone.**

### The repo is now split three ways

`sfdx-project.json` declares two package directories; only the first is packaged.

| Directory             | Holds                                                                                                                                                                                                               | Size   | In package |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------ | ---------- |
| `force-app/`          | The engine — Apex, LWC, objects, fields, permission sets, layouts, quick action, flexipage, flow, credentials, `threejs` + the 68 `Medical_Cart` records (de-branded ex-`Avalo_ACSE`) and their 76 static resources | ~1 MB  | **yes**    |
| `product-data/`       | `Avalo_Medical` (182) CMDT records and their static resources                                                                                                                                                       | 8.3 MB | no         |
| `reference/settings/` | Retrieved `ProductConfigurator` / `RevenueManagement` settings                                                                                                                                                      | —      | no         |

**Superseded 2026-09-11 — see "Medical_Cart" below.** `Sample_Tower`/`Sample_Workstation` (the 37
neutral records this table used to list) are gone from the package entirely, and `Avalo_ACSE` moved
IN under a de-branded name rather than staying excluded. Read the migration entry before touching
`Configurator_Asset__mdt` records, `product3dViewer`'s demo assets, or `ProductConfigProviderTest`.

The split cost **zero code changes** — `classes/`, `lwc/` and `triggers/` were confirmed by grep to
contain no occurrence of `acse`, `avalo` or `capsa`. That is invariant 4 paying off exactly as
intended; excluding a customer family really is moving records and GLBs and nothing else.

**SUPERSEDED 2026-09-11 — `Sample_Tower` and `Sample_Workstation` are gone from the package
entirely.** The paragraph above was written when they were the package's only demo data and stated
they would stay for good; the user later asked for them to be replaced by a real, richer product
instead. See "Medical_Cart" below for what replaced them and why `ProductConfigProviderTest` did not
break.

### Medical_Cart — Sample_Tower/Sample_Workstation retired, Avalo_ACSE renamed in and shipped instead (2026-09-11)

**Deliberately reverses two earlier decisions, both explicitly reaffirmed by the user before this was
done — do not read this as drift.** (1) The paragraph directly above this one, which said
`Sample_Tower`/`Sample_Workstation` stay in the package for good. (2) The lead's own 2026-09-08
instruction, quoted at the top of this Packaging section — _"package mei mat rakh"_ — which excluded
`Avalo_ACSE` from the package entirely. Flagged back to the user before doing it, given the scale of
the rework and that it reopens a decision made by the lead specifically; the user confirmed proceed.
**A real customer's product structure and geometry (dimensions, part layout, BOM shape) is now
shipped inside a reusable, potentially-AgentExchange-listed package, de-branded but not
disguised** — if this asset is ever handed to a competing prospect, that is the tradeoff being made,
knowingly. Do not let a future product follow this into the package without the same explicit
sign-off `Avalo_ACSE` got twice over.

**What moved, mechanically:** `Avalo_ACSE`'s 68 `Configurator_Asset__mdt` records and 38 static
resources (76 files: GLB + `.resource-meta.xml` each) were moved out of `product-data/` (excluded)
into `force-app/` (packaged), with every brand-identifying string replaced by an ordered chain of
literal substitutions — `Avalo ACSE High Cart` → `Medical Cart`, `Avalo_ACSE` → `Medical_Cart`,
`ACSE_` → `MCART_`, `ACSE-` → `MCART-`, `acseCart_` → `medCart_` (avoids a doubled "Cart"), then
plain `acse` → `medCart` for everything else. Applied to CMDT file content, CMDT and static-resource
**filenames** (which carry the DeveloperName), and static-resource `<description>` text. Verified
with a full-text scan for `acse`/`avalo` (case-insensitive) across every touched file after the
rename: zero residue, zero filename collisions, before a single file was moved. `Sample_Tower` (11
records) and `Sample_Workstation` (26 records) plus their 18 `demo*` static resources were deleted
from `force-app/` outright — no rename, no replacement inside the package (the demo hygiene rule
that put them there no longer needs two neutral families once one real one exists).

**The org data had to be renamed too, and this was the non-obvious half of the job.** CMDT is
metadata; `Product2`, `AttributeDefinition`, `ProductComponentGroup`, `ProductClassification`,
`AttributePicklist` and `AttributePicklistValue` are ORG DATA — per this file's own repeated point,
data can never travel with a package and a file-level rename never touches it. Renaming only the
CMDT would have left `Configurator_Asset__mdt.Option_Code__c = 'MCART-HIGH'` pointing at nothing,
since `Product2.ProductCode` in `RCA_ORG` still said `ACSE-HIGH` — silently breaking
`getViewerConfigForProduct`'s product→family join (invariant-critical, see "ONE FLOW SERVES EVERY
PRODUCT") for the real live Configure session, even though the package's own metadata looked
correct in isolation. Fixed with one anonymous-Apex pass doing plain `String.replace` on the `Code`/
`ProductCode`/`Name` fields of the six `Product2` rows, eight `AttributeDefinition` rows, seven
`ProductComponentGroup` rows, one `ProductClassification` row, 41 `AttributePicklistValue` rows and
eight `AttributePicklist` rows carrying an `ACSE` prefix — same replacement rules as the file rename,
so the two sides can never drift apart. **`LIKE 'ACSE\\_%' ESCAPE '\\'` was tried first and matched
nothing** — this org's own already-documented trap (see the `AVM\\_%` entry in Known Traps) recurred
identically here; a plain `LIKE 'ACSE%'` prefix match is what actually works. Verified with a
zero-residue scan across all six object types afterward, and confirmed live: `product3dViewer` calls
`ProductConfigProvider.getViewerConfigForProduct(<MCART-HIGH Id>)` and gets back the full config —
frame, all 7 component groups, all 6 styled attributes (drawer layout, cart colour, bin size,
tilt-front bin count, shelf tiers, divider colour) — with `MCART`/`Medical Cart` throughout and zero
`ACSE`/`Avalo` anywhere in the payload.

**105 orphaned `Configurator_Asset__mdt` records (the old `Avalo_ACSE`, `Sample_Tower` and
`Sample_Workstation` rows) and 56 orphaned static resources were still live in `RCA_ORG` after the
rename** — a deploy never removes what its payload omits (this file's own standing rule), and these
were never told to go. Removed with an explicit `destructiveChanges.xml` per type
(`CustomMetadata` / `StaticResource`), built by querying the org for every `DeveloperName`/`Name`
still carrying the old family values rather than assumed from the file list, then deployed via
`sf project deploy start --metadata-dir <dir>` (a manifest-directory deploy, not `-m` against local
source that no longer exists locally to point at).

**Two deploy/test traps hit here, both worth keeping:**

- **`RunSpecifiedTests` + a failing test rolls back the WHOLE deploy, metadata included — even
  components the CLI printed as individually `"success": true"`.** The first attempt at this
  migration deployed cleanly (`numberComponentErrors: 0`, all 127 components reporting success) and
  still came back `Status: Failed` because the one specified test failed — and because
  `rollbackOnError` defaults `true`, NONE of those "successful" components actually persisted. A
  second, identical-looking `getViewerConfigForProduct` probe run immediately after (as plain
  anonymous Apex, outside the deploy) came back completely empty, which is what exposed the rollback
  — the org genuinely still had the old data. **A deploy's per-component success list is not evidence
  anything is actually in the org if the overall `Status` is `Failed`.** Check the top-level status,
  not the component rows.
- **`AttributeDefinition` (and friends) are invisible inside an `@IsTest` method without
  `SeeAllData=true` — this class's own header comment already said so, and the fix cost a whole
  redeploy cycle by not reading it first.** The rewritten `ProductConfigProviderTest` originally
  asserted the family's `attributes` map was non-empty; that assertion failed **even after the org
  data was correctly renamed and even though the live, non-test behaviour was already proven
  correct** — because `queryDefinitionsByCode`'s `AttributeDefinition` query returns nothing inside
  test context by design, not because anything was wrong. Fixed by dropping the assertion down to
  `config.containsKey('attributes')`, matching every other test in the file, which never asserted on
  `AttributeDefinition`-backed data for exactly this reason.

**`ProductConfigProviderTest.testGetViewerConfig_KnownFamily_ReturnsSchemaValidShape`** now queries
`'Medical_Cart'` instead of `'Sample_Tower'`: frame `optionCode` `MCART-HIGH`, asset
`medCartBaseCart`, attach mode (`frame` carries no `slots` key — that assertion had to change too,
`Sample_Tower` was slot mode and `Medical_Cart` is attach), and the `IV-POLE` accessory option
resolving to `medCartIvPole`. All 156 Apex tests pass, 100%, after every step above.

**`data/demo/avalo-acse/`'s own scripts are only partially updated — see that directory's
`README.md` for exactly what was and was not touched and why.** Short version: the three SOQL
`LIKE 'ACSE%'` filters that would have silently matched nothing against the renamed org data were
fixed, and the literal `'ACSE Demo Quote'` data value was renamed; the `build-*.mjs` generators and
`original-assets/*.original.glb` filenames were deliberately left alone (internal tooling, never
shipped, and a blind rename across 1,200+ lines of generator logic risked breaking a working
pipeline for no customer-facing benefit). **Re-running that pipeline from scratch today will
regenerate ACSE-named output** — the generators, not the shipped package, are what is stale.

### The MANAGED package - namespace `MOSAIC_3D`, built from a SEPARATE project copy (2026-09-12)

**Superseded 2026-12-10: there is now ONE project and ONE package (managed); see "Project layout"
at the top.** The history below explains how the managed package came to be.

**There were TWO packages, in TWO project folders, and this file lived in the unlocked one.**

|                  | Unlocked (this folder)       | Managed                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| ---------------- | ---------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Folder           | `IPT_Revenue_Project`        | `IPT_Revenue_Project_Managed` (sibling; `force-app` + `config` + `sfdx-project.json` only)                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| Namespace        | none                         | `MOSAIC_3D` (registered in `mosaicPackaging`, `aadhar.packaging@mosaic.com`, `00Dak00001F6eL3`)                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| Dev Hub          | `PersonalOrg`                | **`ipt-2`** (`aadhar.2@ipt.com`, `00Dak00001971GF`; namespace linked via Namespace Registries). `PersonalOrg` also has the namespace linked and was used for one day (2026-09-13) while `ipt-2`'s quota was spent - its package `0HodL0000006odFSAQ` (versions 1.0.0.1-5, aliases `Mosaic_personalhub@...`) is retired but not deleted                                                                                                                                                                                                       |
| Package2Id       | `0HodL0000006obdSAA`         | **`0Hoak0000006JJJCA2`** (alias `Mosaic`) - the THIRD managed Package2: `0Hoak0000006J81CAE` (ipt-2, 1.0.0.1-4, all broken) was deleted with its versions on 2026-09-13 so the final build could start again at 1.0.0.1                                                                                                                                                                                                                                                                                                                      |
| Latest           | 0.1.0.1 `04tdL000000oUu9QAE` | **1.2.0.1 `04tak000000h6TZAAY` - RELEASED 2026-09-14** (validated, 81%, ancestor 1.1.0.1; version NAME is plain "Mosaic", number only in the number column). Carries the hotspot sticker behaviour, the warning-bar cover offset and the still-model fit. Earlier releases, all permanent: **1.1.0.1 `04tak000000h4WbAAI`** (2026-09-13, pinned viewer + final flow layout) and **1.0.0.1 `04tak000000h45BAAQ`** (2026-09-13, first). A released version can never be deleted, and components it shipped can only be deprecated, not removed |
| sourceApiVersion | 64.0                         | 66.0 (needed for the `ManagedByNamespace` parameter)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |

Build (managed): `cd ..\IPT_Revenue_Project_Managed; sf package version create --package Mosaic --target-dev-hub ipt-2
--installation-key-bypass --definition-file config/project-scratch-def-shape.json --code-coverage --wait 30`.
Six validated builds per ROLLING 24 hours per Dev Hub (`sf limits api display -o <hub>` ->
`Package2VersionCreates`), and a failed attempt counts. Why two folders: `sfdx-project.json`'s `namespace` is
project-wide, so one folder cannot build a no-namespace unlocked package and a namespaced managed one.
The user chose to keep the unlocked package untouched while the managed one is proven. **Apex fixes go in
BOTH copies** (synced by file copy; `classes/` and `lwc/` are identical, verified by `diff -rq`).

**Version numbering after a release, learned 2026-09-14 at the cost of two refused builds
(refusals do not consume the quota):** (1) the next version after a released one must carry a
HIGHER `major.minor.patch` - `1.1.0.NEXT` after released 1.1.0.1 is refused with _"A released
package version with version number 1.1.0.NEXT already exists"_; (2) **patch versions are not
enabled for this namespace** - `1.1.1.NEXT` is refused with _"Can't create patch version. Log a
case in the Salesforce Partner Community"_ - so every release bumps the MINOR: 1.2.0, 1.3.0, ...
The user wanted "the first version again" and that is impossible: released versions are permanent
and a package with a released version cannot be deleted; the only route to 1.0 again would be a
new namespace, which nobody wants. `versionName` is now plain "Mosaic" so the installer sees no
number in the name; `versionDescription` stays the tagline - no changelog text anywhere.

**The managed package changed Dev Hub twice on 2026-09-13.** In the morning it moved from `ipt-2` to
`PersonalOrg` because `ipt-2`'s quota was spent and the user would not wait; five versions were iterated there
(1.0.0.1-5). In the evening, once `ipt-2` had builds again, the user chose `ipt-2` as the permanent hub and asked
for a clean first version: the old `ipt-2` Package2 and its four broken versions were deleted (`sf package
version delete` x4, then `sf package delete` - allowed because nothing was ever promoted), a new "Mosaic" Package2
was created there, and the final source built as 1.0.0.1. A Package2 belongs to one Dev Hub, so every hub
change is a NEW package Id and a lineage restarting at 1.0.0.1; deleting and recreating a package is the only
way to reset the build counter, and it is the same trade the unlocked package made on 2026-09-12.
**`RCA_ORG`'s Org Shape allowlist (Setup > Scratch Orgs) holds ONE Dev Hub Id, not a list** - entering
`ipt-2`'s Id on 2026-09-12 had silently replaced `PersonalOrg`'s, and the first `PersonalOrg` build failed
`SH-0001` until the user put `00DdL000006kpRB` back; the evening switch back needed `00Dak00001971GF` in that
box again. Whichever hub builds next needs its 15-character Id there. A failed attempt still costs a build.
The `Package2VersionCreates` quota reset sooner than a strict 24 hours from each attempt (both hubs showed
builds available by 16:40 after being exhausted around midday) - check `sf limits api display` rather than
computing it.

**Namespace bugs found and fixed, each a plain string literal naming a packaged component - the compiler
namespaces symbol references (SOQL fields, class names, LWC imports), never strings:**

1. **`ProductConfigurationFlow.FlowIdentifier` stays the PLAIN developer name even when managed** -
   `X3D_Configurator_Product_Config`, no prefix. Proven by probe in `RCA_DEV_ED`: `FlowDefinitionView`
   reports `ApiName = X3D_Configurator_Product_Config, NamespacePrefix = MOSAIC_3D`, RCA validates
   against that ApiName, and inserting the qualified form fails `FIELD_INTEGRITY_EXCEPTION, Wrong Flow
API Name`. A first "fix" that qualified it shipped in 1.0.0.1-1.0.0.3 and broke step 7 (shown as
   `[object Object]` because a DML error reaches the LWC as `pageErrors`, not `message` - `readError`
   now unpacks those). Reverted in 1.0.0.4. Two lessons: a **string that RCA validates is matched
   against RCA's own view of the name, not the Metadata API's** - test which before qualifying; and
   `FlowDefinition` is NOT an Apex SOQL type (`Invalid type: FlowDefinition` at build), it is
   Tooling-API-only. The namespace, where it IS needed (items 3-4), comes from
   `ConfiguratorApiService.packageNamespace()`, which reads this package's own
   `ApexClass.NamespacePrefix` - null when unlocked/unpackaged. Also: `ProductConfigurationFlow` is
   RCA's object, so its registration record SURVIVES an uninstall of our package.
2. **A managed static resource is served at `/resource/<version>/MOSAIC_3D__medCartBaseCart`, but
   `StaticResource.Name` comes back PLAIN (`medCartBaseCart`) with the prefix in the separate
   `NamespacePrefix` field** - to the package's own Apex as well as to the API. An earlier version of this
   entry claimed Name itself arrives qualified; that was an assumption, and the code written on it
   (strip any `ns__`, build the URL from Name) shipped in 1.0.0.1 on the new hub and rendered every model
   as a red placeholder cube - the URL it built had no prefix and 404'd. Proven both ways in `RCA_DEV_ED`
   with a frontdoor session: unprefixed URL -> 302, prefixed URL -> 200 with exactly `BodyLength` bytes.
   `resolveAssetUrl` now selects `NamespacePrefix` and builds `<prefix>__<Name>` when a prefix is present
   (the strip is kept in case Name ever does arrive qualified); `Configurator_Asset__mdt` keeps storing the
   unqualified name. `ProductConfigProviderTest.assertResourceUrl` compares the URL's last segment with
   any `ns__` stripped, because the validation scratch org IS namespaced and the old `endsWith('/name')`
   assertion would have failed the build. Fixed in 1.0.0.2. The corollary that saved a diagnosis:
   `DemoProductSeeder`'s `WHERE Name = 'demoSeedScripts'` works in the managed install, which is the
   proof that Name is plain there.
3. **`callout:Self_Org_API` does NOT find `MOSAIC_3D__Self_Org_API`** - proven live: _"the named
   credential "Self_Org_API" might not exist"_. This file's earlier reading of the packaging guide
   ("no allowlisting needed when the credential ships in the same package") is about the Allowed
   Namespaces list, not name resolution. `ConfiguratorApiService.calloutCredentialName()` is now the
   only source of the name; `DemoProductSeeder`, `testCallout` and the test assertion use it.
4. `PermissionSet.externalCredentialPrincipalAccesses` needs the credential half qualified by hand:
   `MOSAIC_3D__Self_Org_API-Self_Org_API_Principal` (managed copy only). The `<externalCredential>`
   reference inside the Named Credential itself IS auto-qualified.
5. **A PACKAGED Document Builder template does not work in the subscriber org, so the template is NOT
   packaged any more - the setup page CREATES it locally (2026-09-13, from 1.0.0.5).** Two separate
   platform failures with the managed `MOSAIC_3D__Configure_3D_Quote` FlexiPage, both proven by bisection
   in `RCA_DEV_ED` rather than guessed:
   - **Opening it:** the standard Generate Quote Document button builds
     `.../serviceDocument?fsl__pageDeveloperName=Configure_3D_Quote` - the name WITHOUT the namespace -
     and the Document Editor answers _"The page no longer exists"_ with no Apex log. Editing the
     parameter to `MOSAIC_3D__Configure_3D_Quote` opened it. (This later started working on its own;
     never established why. Do not rely on it.)
   - **Rendering it:** Create PDF creates a `QuoteDocument` that sits at `Status = Generating` with
     `ContentVersionDocumentId = null` FOREVER; no PDF, no error, no Apex log. The SAME template deployed
     as a LOCAL FlexiPage (identical metadata, still referencing `MOSAIC_3D:quoteConfigurationSection`
     etc.) goes to `Completed` with a file in seconds. Every component alone, all three together, and the
     grid/visibility-rule header alone all rendered fine as local pages - the only variable left was
     "managed vs local", and it decided it. The render runs as the **Platform Integration User**
     (`CloudIntegrationUser`, permset `ServerSideDocGenC2CPermSet`); giving that user class access to the
     package's Apex changed nothing, and `RCA_ORG`'s integration user has no such access either.
     **Diagnostic that settles it in one query:** `SELECT Name, Status, ContentVersionDocumentId FROM
QuoteDocument ORDER BY CreatedDate DESC` - "processing" toasts and Preview PDF both lie about the
     server-side result.
   - **The standard button offers no template picker.** _"Document Builder supports only one active
     template. The Generate PDF Document button will always use the org default template"_ - set via
     Setup > Document Builder > template > Activate > **Assign as Org Default**
     ([The Cloud Update](https://thecloudupdate.co/how-to-set-up-document-builder-in-salesforce-revenue-cloud/)).
     Verified: once the local template was the org default, the standard button opened it and Create PDF
     completed.

   **What ships now:** `staticresources/quoteDocumentTemplate.json` - the template as compact Tooling
   Metadata JSON (no nulls) with `__NS__:quoteLineTable`-style component names; and setup step 12
   "Create the quote document template", whose **Create template** button
   (`ConfiguratorSetupService.createQuoteDocumentTemplate`) reads the resource, substitutes the namespace
   (`packageNamespace()` or `c`), and `POST`s `{"FullName":"Mosaic_Quote","Metadata":...}` to
   `/tooling/sobjects/FlexiPage` through the Named Credential - the `DemoProductSeeder` pattern. `201`
   confirms the step; `DUPLICATE_DEVELOPER_NAME` counts as done. The step then tells the admin to
   Activate + Assign as Org Default and use the STANDARD Generate Quote Document button. Proven end to end
   on `RCA_ORG` (real Apex, real credential, `c:` components) and on `RCA_DEV_ED` (same JSON via REST,
   `MOSAIC_3D:` components, PDF `Completed`). `flexipages/Configure_3D_Quote` is deleted from BOTH
   folders so a subscriber never sees a duplicate, broken template beside the working one; `RCA_ORG`
   keeps its own unmanaged copy in the org. The custom `Create_Quote_PDF` button built earlier that day
   was deleted again before it ever shipped - the user's call: use the standard button wherever one
   works.

   Tooling-API facts that cost a round each: create takes **`FullName` + `Metadata`** (sending
   `DeveloperName`/`Type`/`EntityDefinitionId` fails "full name must be set"); the local template must
   NOT reuse the packaged one's developer name (a local `Configure_3D_Quote` beside
   `MOSAIC_3D__Configure_3D_Quote` made the editor fail again - resolution by unqualified name finds the
   managed one first); an **active (org-default) FlexiPage cannot be deleted or replaced** via Tooling
   (`DEPENDENCY_EXISTS`) - deactivate in Setup first - though it CAN be `PATCH`ed, which is how its
   package-component references were stripped to let the package uninstall; and a local template that
   references packaged LWCs blocks `sf package uninstall` exactly like the Experience site does.

**A managed Named Credential is LOCKED in the subscriber org** ("Cannot modify managed object ...
NamedCredentialParameter ... state=installed") - since February 2026 they default to _developer
control_. The External Credential's principal fields (Client ID/Secret, Identity Provider URL) stay
editable regardless. The fix is a parameter on the Named Credential, set BEFORE packaging:

```xml
<namedCredentialParameters>
    <parameterName>ManagedByNamespace</parameterName>
    <parameterType>ManagedByNamespace</parameterType>
    <parameterValue>["SubscriberMode"]</parameterValue>
</namedCredentialParameters>
```

Verified live: after 1.0.0.2 the URL saved. The two "Managed Package Access" fields on the Setup page
(_Created By Namespace_, _Allowed Namespaces for Callouts_) do not unlock anything - the second only
matters for a credential the subscriber created locally. The developer docs page that documents this
renders its code sample client-side, so search engines and WebFetch (403) never surface it; it was read
through `https://r.jina.ai/<url>`, which is the way to read any developer.salesforce.com page from here.

**`--skip-validation` DOES NOT WORK for this managed package - the install fails with
`Flow(X3D_Configurator_Product_Config): Definition for component c:product3dViewer can not be found`.**
The validation build org is what rewrites `c:` component references (flow screen, flexipages) to
`MOSAIC_3D:`; skip it and the artifact still says `c:`. Its separate 500/day quota is therefore
useless here. Tried 2026-09-13 as `ipt-2` 1.0.0.5 to dodge the 6/day cap; deleted. The
`Package2VersionCreates` limit is a ROLLING 24 hours, not a calendar day - `sf limits api display -o <hub>`
shows the remaining count.

**Before spending a build, prove the fix in the install org and run the touched tests on `RCA_ORG`.** The
user's build quota is the scarce resource and they have said so bluntly. What worked on 2026-09-13: probe
the real URL/name in `RCA_DEV_ED` (a frontdoor session - `GET /secur/frontdoor.jsp?sid=<accessToken>` into
a `WebRequestSession`, then fetch `/resource/...`; a bare `sid` cookie or Bearer header gets 302/404 even
for URLs that are fine), deploy the changed classes to `RCA_ORG` with `RunSpecifiedTests`, and only then
build. Also: `RCA_ORG` rejects a `RunSpecifiedTests` deploy that touches `DemoProductSeeder` (0% coverage,
no test class) - use `NoTestRun` for that class; the package build's overall 81% still passes.

**Uninstall/install cycles on `RCA_DEV_ED` are the user's to run** - they said so on 2026-09-13 after I
started deactivating the packaged flow for them. Offer, do not start.

**A BETA managed version cannot be upgraded** - _"You cannot upgrade a beta package ... you must first
uninstall the existing version."_ Every iteration on `RCA_DEV_ED` is uninstall + install until a version
is promoted to Released, and promoting locks that version. Unlike the unlocked package, org data set by
hand (Named Credential URL, principal secret) is lost on each uninstall.

Still true from the unlocked package and unchanged: `classes/`, `lwc/`, `triggers/` and `staticresources/`
are identical between the two folders (`diff -rq`); only `Configurator_User.permissionset-meta.xml`
(principal access) and the Named Credential (placeholder URL + `SubscriberMode`) differ; `product-data/`
is not in the managed folder at all. `RCA_ORG` received the synced classes, the setup guide LWC and the
`quoteDocumentTemplate` resource on 2026-09-13 (`namedCredentials/` and `externalCredentials/` still never
go there), and holds a local `Mosaic_Quote` created by the real button as its proof.

**The setup page has 12 steps now** (step 11 = Document Builder permission set, step 12 = create the
quote document template); `ConfiguratorSetupServiceTest` asserts 12. The "ONE list of 11" entry further
down is from 2026-09-12 and predates step 12.

**Cleaning `RCA_DEV_ED` between managed installs, in the order that actually works (2026-09-13):** delete
the seed data first (products by the explicit ProductCode list in the seed scripts, attributes by
`Code LIKE 'MCART%'`, classifications via `Product2.BasedOnId` + `ProductClassificationAttr`, the demo
quote with its `QuoteDocument`s and `ContentDocument`s, opportunity, flow registration + assignment,
category "Clinical Carts" - NOT "Hardware Catalog" or the "One Time" selling model, both pre-existed);
then deactivate the packaged flow (Tooling `PATCH FlowDefinition {activeVersionNumber:0}` - re-query the
Id, it changes on every reinstall), remove `MOSAIC_3D` permset assignments, remove the packaged button /
quick action from the Quote layout, empty `col1` on the site's Home and publish (retrieve
`DigitalExperienceBundle:site/Virtual_Showroom1`, and strip `geoBotsAllowed` from the site
`content.json` or the deploy fails), strip package components out of any local Document Builder page;
then `sf package uninstall`. Two things resist: **lifecycle-managed `Asset`s** (created by an order test
on 2026-09-12) cannot be deleted through DML and pin the demo Account - leave it, the seed reuses it;
and an **org-default FlexiPage** (`Mosaic_Quote`) has to be deactivated in Setup before it can go.

### The unlocked package

**THE PACKAGE MOVED TO A SECOND DEV HUB ON 2026-09-12 - `PersonalOrg` (`aadhar@sfdc.com`,
`00DdL000006kpRB`). Build there, not in `RCA_ORG`.**

```
Package Id                   0HodL0000006obdSAA   ("Mosaic", Dev Hub = PersonalOrg)
Current version              0.1.0.1   04tdL000000oUu9QAE   <- validated, 81% coverage, built 2026-09-12; content == RCA-hub 0.1.0.17
Install URL                  https://login.salesforce.com/packaging/installPackage.apexp?p0=04tdL000000oUu9QAE
Build                        sf package version create --package Mosaic --target-dev-hub PersonalOrg --installation-key-bypass
                               --definition-file config/project-scratch-def-shape.json --code-coverage --wait 30
```

Why: the `RCA_ORG` Dev Hub's six-builds-a-day cap was exhausted twice in two days of iterating with
the user, and a scratch org cannot be a Dev Hub, so the user's own idea - a second Developer Edition
org as a second hub with its own counter - is the only way to get more builds. Cost, accepted
knowingly: a new package Id and a lineage restarting at 0.1.0.1, so orgs holding the old package
must uninstall and reinstall rather than upgrade. Two things had to be true and were: `PersonalOrg`
already had Dev Hub + 2GP enabled (it held one package), and **`RCA_ORG` had to allowlist
`00DdL000006kpRB` under Setup > Scratch Orgs** for the Org Shape - the first build failed `SH-0001`
until the user did that. `config/project-scratch-def-shape.json` is unchanged (`sourceOrg` is still
`RCA_ORG`'s Id - the shape belongs to the source, the hub only borrows it).

The old package (`0Hohg0000000EfhCAE`, Dev Hub `RCA_ORG`, last version **0.1.0.17**
`04thg00000057iPAAQ`) is retired, not deleted; its aliases live on in `sfdx-project.json` under
`Mosaic_RCAhub@...` for the record. Everything below this line about 0.1.0.x versions refers to
that old lineage.

```
OLD Package Id               0Hohg0000000EfhCAE   (Dev Hub RCA_ORG - retired 2026-09-12)
OLD last version             0.1.0.17  04thg00000057iPAAQ
```

**0.1.0.17** = the brand: package named "Mosaic - 3D Product Configurator for Revenue Cloud", app
"Mosaic" with the mosaic-cube logo, tab "Mosaic Setup", tagline "Build it part by part, in 3D." on
the setup page, no `postInstallUrl`. Superseded the same day: **.16** (interim tagline), **.15**
("Prism 3D" + the framed post-install URL that rendered as a broken page), **.14** (single-list
guide, no Remote Site Setting). Everything before is history.

**THE PRODUCT IS CALLED "MOSAIC" - chosen by the user 2026-09-12 after four rounds of names.**
Tagline, the user's own words: **"Build it part by part, in 3D."** Their reasoning for both is
exactly right: a mosaic is a whole picture assembled from separate pieces, which is what a
configurator does with options; and "in 3D" (not "then see it in 3D") because the building itself
happens in the 3D model, it is not a preview after the fact. Rejected on the way, so nobody
re-suggests them: technical coinages (Cubik, Vertex, Mesh, Voxel, Trideo), "Prism 3D" (shipped
briefly in 0.1.0.15), interaction names (Orbit, Morpho, Sculpt), and my first tagline "Piece by
piece, from every angle" (0.1.0.16 only). The user's brief was _"descriptive, short, sounds like a
name, NOT built from technical terms."_

Where the brand lives now: app label "Mosaic" with the logo and header colour; tab "Mosaic Setup";
the setup page shows the logo beside "Mosaic · Build it part by part, in 3D." (imported via
`@salesforce/contentAssetUrl/Mosaic_Logo`); and the **package itself was renamed with
`sf package update`** to "Mosaic - 3D Product Configurator for Revenue Cloud" with the tagline
leading its description, so the install page carries the brand too. API names (`Configurator_3D`,
`Configurator_Setup`, `Package2Id 0Hohg0000000EfhCAE`) are unchanged.

**Corrected the same afternoon: the package is named just "Mosaic"** and its description is
_"Mosaic - build it part by part, in 3D. A 3D product configurator for Revenue Cloud."_ - the user
rejected the long "Mosaic - 3D Product Configurator for Revenue Cloud" name and a description that
named Three.js: _"who shows library name in description, man."_ Right: the install page is customer-
facing branding, not a tech spec. Both are package-level fields set with `sf package update`, so the
fix needed **no new version** - it shows on every install page and Installed Packages row
immediately. `versionDescription` in `sfdx-project.json` matches for future builds.

**`sfdx-project.json` now uses the short alias `Mosaic`** (`package: "Mosaic"`, aliases
`Mosaic@0.1.0-N`) - NOT the package's full org-side name. Two things bit in a row after the rename:
(1) the CLI (2.104) could not resolve `"Mosaic - 3D Product Configurator for Revenue Cloud"` as an
alias at all - both `--package <that name>` and `--package 0Ho...` failed with "isn't defined in
sfdx-project.json" / "couldn't find a package directory", while a short alias with no `-` in it
resolved immediately; (2) a build that was still in flight when the file was edited **rewrote the
whole `packageAliases` block on completion from its own in-memory copy**, silently undoing the
rename. So: build with `--package Mosaic`, and never edit `sfdx-project.json` while a version
create is running.

The logo is a **cube whose three faces are 2x2 tiles with gaps** - mosaic + 3D in one glyph -
generated by `scripts/tools/make-app-logo.mjs` (pure Node, no image library: 4x supersampled
polygon raster + hand-rolled PNG encoder; the first run produced rainbow stripes because the
background used 0-255 values where the cube used 0-1) into `contentassets/Mosaic_Logo.asset` +
`-meta.xml`; `CustomApplication.brand` references `<logo>Mosaic_Logo</logo><logoVersion>1</logoVersion>`
with header `#1B3A8F`. A `ContentAsset` cannot be renamed - `Prism3D_Logo` was deleted from
`RCA_ORG` and `Mosaic_Logo` deployed fresh.

**`postInstallUrl` must be an absolute `https://` URL - the CLI rejects a relative Lightning path
before even submitting.** There is no supported way to land an installer on a page inside the
org after "Done". The workaround shipped in 0.1.0.15 is
`https://login.salesforce.com/?startURL=%2Flightning%2Fn%2FConfigurator_Setup`: the install page
itself lives on login.salesforce.com, so the admin holds a session there and `startURL` bounces
them into their own org at the setup tab. **Tested and REMOVED the same day.** The install page
renders `postInstallUrl` inside an IFRAME under "Upgrade Complete - please review the instructions
below", and login.salesforce.com refuses to be framed, so the admin saw a broken-page icon (a "View
in another browser" link beside it would have worked, but a grey box with a sad-face icon is worse
than nothing). `postInstallUrl` is out of `sfdx-project.json` from 0.1.0.16 on. If a post-install
panel is ever wanted, it has to be a page that ALLOWS framing - a hosted static HTML page saying
"App Launcher, Prism 3D, Setup" - not anything on a Salesforce domain.

**Versions 0.1.0.8 -> 0.1.0.12 were all built on 2026-09-11**, each superseding the last within
hours as the user's live install test surfaced gaps (see the two "setup guide" sections below):
**.8** `04thg000000578vAAA` seed button + Mark-as-complete, but with hardcoded RCA_ORG Ids in the
seed scripts and both credential URLs leaking RCA_ORG's domain; **.9** `04thg00000057KDAAY` two-tab
guide, Test callout, principal access, External Credential placeholder; **.10** `04thg00000057LpAAI`

- Pricing Setup Sync route; **.11** (stale quick action - never handed out); **.12** flow renamed to
  `X3D_Configurator_Product_Config`, one-click Register, `Quote.Create_Showroom_Link` from the org.

**A Developer Edition Dev Hub allows SIX package version creates per day**, and the sixth was .12.
The seventh attempt failed `REQUEST_LIMIT_EXCEEDED ... reached its daily limit`. The change it was
meant to carry - `applyFlowActivation` repointing a registration record that still names the old
`_Clone` flow instead of inserting a second one - is deployed to `RCA_ORG` and in local source, and
becomes **0.1.0.13** whenever the next build runs. Until then an org upgrading from .8-.11 has one
manual edit: open the existing Product Configuration Flow record and change Flow Identifier to
`X3D_Configurator_Product_Config`. Budget builds accordingly: a day of iterating with the user burns
the whole allowance by mid-afternoon.

**0.1.0.8 (2026-09-11) is the first version meant to be followed blind from the setup page.** It
carries everything from the 2026-09-11 work: Medical_Cart in place of the two sample families, the
Load Demo Product Data button (with the hardcoded-Id bug fixed - see below), Mark-as-complete
self-confirmation, the placeholder Named Credential URL, the reordered and click-by-click setup
steps, and NO QuoteLineItem/OrderItem layouts. **0.1.0.7** `04thg00000056mLAAQ` was the first
validated build but its seed button only worked in `RCA_ORG` and it still shipped the two layouts -
do not hand it out.

Earlier versions, kept only to read the history by: **0.1.0.1** `04thg00000054SnAAI` (first build,
failed to install - carried the External Client App), **0.1.0.2** `04thg00000054UPAAY` (first
version that installed), **0.1.0.3** `04thg00000054ZFAAY` (added the setup guide, but shipped its
tab hidden on every profile), **0.1.0.4** `04thg00000054arAAA` (tab visible, but in no app, so the
page still 404'd, and two of its Setup links were wrong), **0.1.0.5** `04thg00000054cTAAQ` and
**0.1.0.6** `04thg00000054nlAAA` (the coverage work, 156 tests, 84.3% on package classes — both
still `--skip-validation` builds). **0.1.0.7** `04thg00000056mLAAQ` is the one to actually install
or promote from — see "CONFIRMED 2026-09-11" a few sections below for how it was built.

**Unlocked, no namespace.** `RCA_ORG` is the Dev Hub (confirmed: `sf package list -v RCA_ORG`
returns cleanly) and `Organization.NamespacePrefix` is null. Unlocked + no namespace needs no
registration and no coverage gate, so it was the fastest way to find out what actually packages.
Registering a namespace and moving to managed 2GP is still open and is a **stop and ask** item —
it decides the AgentExchange path.

### THE VALIDATION BUILD FAILS FOR ONE REASON, NOT 528

The first `sf package version create` (no `--skip-validation`) returned **528 errors**. They are
one cascade:

```
(7)   Quote.Saved_Configuration__c: Entity 'Quote' not found.
(8)   QuoteLineItem.Configuration_Payload__c: Entity 'QuoteLineItem' not found.
(10)  Configure_3D_Quote: This org does not have access to Lightning pages of type ServiceDocument.
(526) X3D_Configurator_..._Clone: configuratorContext (Variable) - "apexClass" is invalid.
(528) Can't create package version. This package may be attempting to reference features or
      org settings, and you either didn't specify a definition file, or it contains an error.
```

Package version creation **spins up a fresh scratch org from `config/project-scratch-def.json`** and
validates the metadata there. That scratch org had no Quotes, no Orders, no Revenue Cloud, no
Document Builder and no RCA managed package. With `Quote`/`QuoteLineItem` absent, every Apex class
that touches them fails to compile, which is errors 11-525 — _"Variable does not exist: root"_,
_"Invalid type: QuoteLineItem"_ and friends. **None of those are real defects.** Do not go fixing
Apex on the strength of that error list; fix the scratch org definition instead.

The tell that it is environmental, not structural: `AttributeDefinition.Code`,
`ProductRelatedComponent`, `ProductSellingModelOption`, `OrderItem.QuoteLineItemId` and
`Order.QuoteId` are all reported missing, and those are RCA objects/fields that demonstrably exist
in `RCA_ORG`.

### `--skip-validation` is the working route, and its caveat is real

`sf package version create --skip-validation` **succeeds**, producing the version above. The CLI's
own warning is the thing to keep in mind:

> _"Skipping validation suppresses errors that usually surface during package version creation.
> Instead, these errors surface at a later stage, such as installation or post-installation."_

So the artifact exists and is installable, but **nothing has installed it yet** — `IsReleased` and
`ValidatedAsync` are both `False`. Until it is installed into a real RCA-enabled org, "it packages"
is the honest claim and "it works when installed" is not. A version built this way also cannot be
promoted to released.

### RCA _CAN_ BE PUT IN A SCRATCH ORG — via ORG SHAPE. Corrected 2026-09-08, same day.

**This entry originally concluded "RCA cannot be enabled in a scratch org from this Dev Hub" and
that conclusion was WRONG.** It was drawn from two probes that only ever tested `features` and
`settings` in a scratch definition file. The user pushed back with the obvious question — _"RCA_ORG
is RCA enabled, to uski scratch org bhi to aisi hi hogi na"_ — and they were right, by a mechanism
neither probe touched. Kept in full below because the ruled-out names are still worth not retrying,
and because this is the fourth time in this project that "the platform can't do X" turned out to
mean "I tested one of the three ways to do X."

**A scratch org is not a copy of the Dev Hub.** It is built fresh from a definition file, and the
Dev Hub only supplies _entitlements_. That much was right, and it is why `features` and `settings`
both failed. What it misses is **Org Shape for Scratch Orgs**, which does exactly what the user
described: a scratch org that emulates a source org's features and preferences.

**Working recipe, verified live:**

1. `enableShapeExportPref` on `DevHubSettings` was `false`. **It is metadata-controllable** — deploy
   a `DevHub.settings-meta.xml` with it `true`. No Setup clicking needed for this half.
2. `sf org create shape -o RCA_ORG` -> shape `3SRhg0000003X5tGAE`, status Active.
3. **Setup step, unavoidable and API-invisible:** the SOURCE org must allowlist the Dev Hub.
   **Setup -> Development -> Scratch Orgs** (the page is at `/lightning/setup/ShapeGrantAccess/home`,
   _not_ under a heading called "Org Shape"), box titled _"Allow a Dev Hub org to create scratch orgs
   using this org's shape."_ Here source org and Dev Hub are both `RCA_ORG`, so it allowlists itself.
   **It demands the 15-character org id** (`00Dhg0000040HPx`) — an 18-character id is rejected.
   Without this, `sf org create scratch` fails `RemoteOrgSignupFailed ... SH-0001`.
4. Scratch def is then just `{ "orgName": "...", "sourceOrg": "00Dhg0000040HPx" }` — no `edition`,
   no `features`, no `settings`; the shape supplies them. Creation takes **~6 minutes** versus ~18
   seconds for a plain Developer scratch org, which is itself the signal that it is provisioning
   more.

**What the shape actually delivered**, confirmed by querying the resulting org:

| Present                                                                                                                         | Still missing               |
| ------------------------------------------------------------------------------------------------------------------------------- | --------------------------- |
| `ProductRelatedComponent`, `ProductSellingModel`, `ProductSellingModelOption`, `ProductComponentGroup`, `ProductClassification` | `OrderItem.QuoteLineItemId` |
| `QuoteLineItem.ParentQuoteLineItemId`, `AttributeDefinition.Code`                                                               | `Order.QuoteId`             |
| Document Builder — the `ServiceDocument` FlexiPage error disappeared                                                            |                             |

So every object and field that broke the non-shape install is there. Only the two Order-side RCA
fields are absent, which is what `OrderItemConfiguration` (trigger + test) and
`ConfigurationSnapshotService.applyQuoteLineConfiguration` depend on — treat that as the remaining
known gap, not as a general failure.

**CONFIRMED 2026-09-11 — this worked, first attempt, no Order-side obstacle in practice.** A
dedicated `config/project-scratch-def-shape.json` (`{ "orgName": "...", "sourceOrg":
"00Dhg0000040HPx" }`, kept separate from `config/project-scratch-def.json` rather than overwriting
it) plus `sf package version create --target-dev-hub RCA_ORG --installation-key-bypass
--definition-file config/project-scratch-def-shape.json --code-coverage` (no `--skip-validation`)
produced:

```
Version               0.1.0.7   Package2VersionId 05ihg00000003CPAAY
Subscriber Version Id 04thg00000056mLAAQ
Validation Skipped    false     <- the field that actually matters
Code Coverage          83.00%   Code Coverage Met  true
Build Duration         350s
```

**`Validation Skipped: false` is the field to check, not `ValidatedAsync`** — the latter reads
`false` here too, but that tracks whether validation ran asynchronously (it did not; this build was
synchronous, which is what `--wait` without `--async-validation` produces), not whether validation
happened at all. The `Order.QuoteId`/`OrderItem.QuoteLineItemId` gap recorded above turned out not to
block anything — either the shape had since caught up, or the validation scratch org's exact schema
differs slightly from a direct `sf org create scratch --shape`; not independently re-verified, but
the build succeeded end to end regardless. **Two flags this file's own prior command example was
missing and that failed the first two attempts**: `--target-dev-hub` (there is no default Dev Hub
set, so omitting it is `NoDefaultDevHubError`) and exactly one of `--installation-key` /
`--installation-key-bypass` (omitting both is a flag-validation error, not a silent default).

This is the package's first version NOT built with `--skip-validation`, and it can be promoted to
released — the earlier versions (0.1.0.1 through 0.1.0.6) cannot be. Same package, same
`Package2Id`, so it inherits the full alias history; `sfdx-project.json`'s `packageAliases` gained
`...@0.1.0-7` automatically.

Everything below is what was tried BEFORE Org Shape, and stays true on its own terms.

Two probes, in order.

**1. It is not a `features` value.** Probed with a deliberately fake canary alongside the candidates
so the error format could be trusted — **all rejected identically** as `is not a valid Features
value`: `RevenueCloud`, `RevenueLifecycleManagement`, `ProductCatalogManagement`,
`SalesforceContracts`, `IndustriesRevenue`, and the canary. Don't retry them.

**2. It is a `settings` value, and the platform refuses it.** `reference/settings/` holds the real
retrieved setting names, so the scratch def was given
`productConfiguratorSettings.enableProductConfigurator` and `revenueManagementSettings.enableCoreCPQ`
/ `groupsEnabled`. The scratch org **was created**, then:

```
[Error] ProductConfigurator : Not available for deploy for this organization
[Error] RevenueManagement   : Not available for deploy for this organization
```

Confirmed by querying that scratch org directly:

| Present                                                                  | Missing                                          |
| ------------------------------------------------------------------------ | ------------------------------------------------ |
| `Quote`, `QuoteLineItem`, `OrderItem`, `Product2`, `AttributeDefinition` | `ProductRelatedComponent`, `ProductSellingModel` |

**`quoteSettings.enableQuote` and `orderSettings.enableOrders` DO work and are now in
`config/project-scratch-def.json`** — they are what brings `Quote`/`QuoteLineItem`/`OrderItem` in,
and they remove the bulk of the 528-error cascade. Only the RCA-specific objects and fields remain
unreachable. Note `AttributeDefinition` exists as a core Product Catalog object while the build
still reported `AttributeDefinition.Code` missing, so object presence is not field presence.

_"for this organization"_ is the operative phrase: this is a **Developer Edition Dev Hub with no
Revenue Cloud entitlement to hand out.** The escalation path is a partner/ISV Dev Hub licensed for
Revenue Cloud, not a different feature string. Salesforce Help's _"Enable Revenue Cloud Features in
Your Scratch Org"_ article (`ind.add_revenue_cloud_licenses.htm`) would confirm the entitlement
model, but Help pages are JS-rendered and do not extract — the same trap this file already records
for the LMS channel article, so it needs a human with a browser or Salesforce support.

**Consequence for install testing:** the package cannot be installed into `RCA_ORG` (that is the
packaging org and the same components exist there unmanaged, so they would collide), and it cannot
be installed into a scratch org (no RCA). **A separate RCA-enabled org is a hard prerequisite for
verifying the package at all** — worth asking the lead for one before any further packaging work.

### INSTALL TESTED 2026-09-08 — the package REQUIRES RCA, and that is a prerequisite, not a defect

A scratch org (`PKG_TEST`, 7 days) was created from the improved definition and `04thg00000054SnAAI`
installed into it. **The install failed, and so did a plain `sf project deploy start` of `force-app`
into the same org.** Both roll back completely — verified afterwards that `Showroom_Token__c`,
`Configurator_Asset__mdt` and `Configurator_Admin__c` are all absent.

The package install reported exactly **one** blocking error, because installs abort on the first:

```
FlexiPage(Configure_3D_Quote): "This org does not have access to Lightning pages of type
ServiceDocument."          <- Document Builder is not enabled
```

The direct deploy is the useful one, since it reports every component at once. Root causes, all
distinct and all RCA:

| Missing in a non-RCA org                                    | Breaks                                                                                                  |
| ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| `QuoteLineItem.ParentQuoteLineItemId`                       | `ConfigurationSnapshotService`, `QuoteDocumentController`, `ShowroomController` + every dependent class |
| `ProductSellingModel` / `ProductSellingModelOption`         | `ProductConfigProvider`, `ProductConfigProviderTest`                                                    |
| `ProductRelatedComponent`                                   | `ProductConfigProvider`                                                                                 |
| `AttributeDefinition.Code`                                  | `ProductConfigProvider`, `ConfigurationSnapshotService`                                                 |
| `ProductConfig.ConfiguratorContext` (RCA managed Apex type) | the cloned flow's `configuratorContext` variable                                                        |
| Document Builder (`ServiceDocument`)                        | `Configure_3D_Quote` FlexiPage                                                                          |

Then a cascade: `Showroom_Guest` can't grant a class that failed to compile, and `configuratorBridge`
can't resolve `ProductConfigProvider` as an Apex action.

**A useful distinction the probe made concrete: object presence is not field presence.**
`QuoteLineItem` and `AttributeDefinition` both EXIST in the scratch org (`quoteSettings.enableQuote`
brought the first in), while `ParentQuoteLineItemId` and `Code` do not — those are fields RCA adds
to standard objects. So "is the object there" is never a sufficient check.

**Conclusion: Revenue Cloud Advanced is a hard install prerequisite for this package**, exactly as
Sales Cloud is for a Sales Cloud add-on. That is the correct and expected shape for this asset and
should be stated as a requirement in the install guide, not engineered around. Two consequences
worth accepting rather than fighting:

- **The package cannot be smoke-tested in a scratch org, at all, from this Dev Hub.** Not the
  install, not a deploy, not the Apex tests.
- **Verification needs a real RCA-enabled org that is not `RCA_ORG`** (which cannot be used: it is
  the packaging org and holds the same components unmanaged, so they would collide). Getting one is
  the gating dependency on all remaining packaging work.

If a partial, RCA-free install ever becomes a requirement (e.g. to demo the viewer standalone), the
split would have to be a **second package** holding only `product3dViewer`, `threejs`,
`Configurator_Asset__mdt` and `ProductConfigProvider`'s metadata-only paths — none of which was
attempted, and which the single-seam invariant would need re-examining first.

### INSTALLED AND VERIFIED 2026-09-08 — `04thg00000054UPAAY` into an Org-Shape scratch org

**`Successfully installed package [04thg00000054UPAAY]`** (version 0.1.0.2, the one with the
External Client App removed). Verified by query, not by assumption:

| Component                                                                                       | Result                          |
| ----------------------------------------------------------------------------------------------- | ------------------------------- |
| `Showroom_Token__c`, `Configurator_Admin__c`                                                    | present                         |
| `Quote.Saved_Configuration__c`, the three `QuoteLineItem` fields, `OrderItem.Configured_SKU__c` | present                         |
| `Configurator_Asset__mdt` records                                                               | **37** — both sample families   |
| Apex classes + `OrderItemConfiguration` trigger                                                 | all present                     |
| LWC bundles                                                                                     | all **9**                       |
| `Configure_3D_Quote` FlexiPage                                                                  | present, type `ServiceDocument` |
| `X3D_Configurator_Product_Config_Clone` flow                                                    | present and **Active**          |
| Static resources                                                                                | 18                              |
| `Configurator_User`, `Showroom_Guest`                                                           | present                         |

**The managed RCA configurator came with the shape too** — `ProductConfig` ("Default Product
Configurator Flow") is in the scratch org, which is why our clone installed and activated.

**Functional smoke test passed.** `ProductConfigProvider.getViewerConfig('Sample_Tower')` in the
freshly installed org returns the full correct config: `mode: slot`, frame `Rack Frame 42U` with 10
slots, three steps (Capacity/Compute/Power) with labels, slot sizes and versioned asset URLs.
`attributes` is `{}` because RCA `AttributeDefinition` rows are org data and no setup script has
run there — expected, not a defect.

**Apex tests: 105 ran, 99% pass, org-wide coverage 71%.** The single failure is a **pre-existing
repo bug, not a packaging problem**:

```
ProductConfigProviderTest line 20
Expected: /resource/demoFrameTwrGlb   Actual: /resource/1788878553000/demoFrameTwrGlb
```

The assertion still expects the **unversioned** URL from before the 2026-09-07 versioned-static-
resource fix. `resolveAssetUrl` returns an unversioned URL only when the resource name is absent
from the org, so this assertion can only pass in an org where `demoFrameTwrGlb` is missing —
i.e. it has been passing for the wrong reason. One-line fix; not applied here.

#### The post-install sequence, as actually performed

This is the verified order, and step 1 is the one that is easy to miss:

1. **Assign the permission set licenses FIRST** — `IndustriesConfiguratorPsl` and
   `RevenueLifecycleManagementUserPsl`. Without them, assigning `Configurator_User` fails with
   _**"The user license doesn't allow the permission: HeadlessConfiguratorUser"**_, because that
   permission set now carries the `HeadlessConfiguratorUser` user permission. **An Org Shape brings
   features and objects but not licences**, so the PSLs have to be granted explicitly even though
   the shape came from a fully-licensed org.
2. `sf org assign permset --name Configurator_User`.
3. Seed the org-default `Configurator_Admin__c` (`Showroom_Base_URL__c`,
   `Showroom_Link_Expiry_Days__c`) — custom setting _records_ never travel in a package.
4. Everything in the "will never carry" list below: Named Credential secret, Experience site,
   org-wide email address, RCA product data, decision table refresh.

### The install guide is a PAGE IN THE ORG, not just a document — built 2026-09-08

`ConfiguratorSetupService` + `configuratorSetupGuide` + FlexiPage `Configurator_Setup` + CustomTab
of the same name. An admin opens **App Launcher -> 3D Configurator Setup** after installing and gets
a nine-step checklist that is **checked live against that org**, not a static list. Reachable at
`/lightning/n/Configurator_Setup`.

Each step carries: a title, _why it matters_ (so nobody skips one they do not understand), the live
detail, a link straight to the right Setup page, the Quick Find term as a fallback, and for three of
them a button that just does it.

**Auto-detected and auto-fixable:** the two permission set licences, the `Configurator_User`
permission set, and the `Configurator_Admin__c` organisation default (inline form).
**Auto-detected only:** Named Credential presence, a verified org-wide email address, Experience
sites and their status, and whether any `ProductConfigFlowAssignment` exists.
**Reported as manual because they genuinely cannot be detected:** the decision table refresh and the
Quote page layout work.

**Queryability was probed before building, not assumed.** `NamedCredential`, `Network`,
`OrgWideEmailAddress`, `ProductConfigFlowAssignment`, `PermissionSetLicenseAssign` and
`PermissionSetAssignment` are all SOQL-queryable; **`ExternalCredential` is NOT**, which is why the
credential step checks the Named Credential and then tells the admin what to confirm by eye rather
than pretending to verify the secret.

**The design rule to keep:** a step whose state cannot be determined is reported as `manual`, never
guessed. A checklist that ticks something off wrongly is worse than one that admits it cannot tell.

Verified live in `RCA_ORG`: 5 steps `done`, 4 `manual`, and the detail lines were correct
(both licences, the permission set, the real base URL, the real org-wide address, 7 flow assignments
and 287 asset records).

**Traps hit building it, all separate deploy failures:**

- **`any` is a reserved identifier in Apex.** `Integer any = [SELECT COUNT() ...]` fails to compile
  with _"Identifier name is reserved: any"_. Same family as the `list` / `json` / `date` trap this
  file already records: never name a local after a type or keyword.
- **A FlexiPage region holds `itemInstances` > `componentInstance`, not `componentInstances`.** The
  plural form deploys as _"Property 'componentInstances' not valid in version 64.0"_. Copy the shape
  from an existing working flexipage rather than writing it from memory.
- **A top-level `AppPage` region must not declare `<mode>Replace</mode>`** — _"specifies mode
  'REPLACE' but a parent region enabling that mode doesn't exist."_ Drop the element entirely.
- **`CustomTab` rejects `<available>`** when the tab points at a FlexiPage.
- **Static `id` attributes are illegal inside a `for:each`** (`LWC1041`), even when only one
  iteration renders the element. Wrap the input inside its `<label>` instead of pairing `for`/`id`.
- **A CustomTab deployed as metadata is HIDDEN on every profile, so the page is invisible even to
  the admin who deployed it.** The deploy reports success and the FlexiPage is genuinely there;
  nothing announces that the tab cannot be seen. Tab visibility is a separate grant, exactly like
  the field-level-security trap this file already records for fields. Fix belongs in the permission
  set so it travels with the package:
  ```xml
  <tabSettings>
      <tab>Configurator_Setup</tab>
      <visibility>Visible</visibility>
  </tabSettings>
  ```
  **The diagnostic is `TabDefinition`**: it only returns tabs the running user can actually see, so
  a tab that deployed fine but returns nothing from
  `SELECT Name FROM TabDefinition WHERE Name = '...'` is present-but-hidden, not missing. Note
  permission sets use `tabSettings`/`visibility` (`Visible`, `Available`, `None`) while profiles use
  `tabVisibilities`/`DefaultOn` - they are not interchangeable.
- **Tab visibility is NECESSARY BUT NOT SUFFICIENT - the tab must also live in a Lightning App.**
  After the `tabSettings` fix above, `TabDefinition` returned the tab and
  `/lightning/n/Configurator_Setup` still answered **"Page doesn't exist"**. The missing piece was a
  `CustomApplication`. `applications/Configurator_3D.app-meta.xml` (label "3D Configurator",
  `navType Standard`, `uiType Lightning`, `<tabs>Configurator_Setup</tabs>`) plus an
  `applicationVisibilities` entry on `Configurator_User` fixed it. **The diagnostic that actually
  proves it is `AppMenuItem`** - `SELECT Name, Type, IsVisible, IsAccessible FROM AppMenuItem` now
  returns `Configurator_3D / TabSet / true / true`. Note `AppMenuItem` in this org lists only apps,
  never `Type = 'Tab'` rows, so an empty result when filtering for a tab proves nothing. A packaged
  asset should ship its own app anyway, so this is the right shape rather than a workaround.
- **The Decision Tables Setup node is PLURAL: `/lightning/setup/DecisionTables/home`.** The singular
  `/lightning/setup/DecisionTable/home` is a 404, which is the whole of that bug. Setup does call it
  "Decision Tables" (Feature Settings -> Decision Explainer -> Decision Tables), so every
  "Setup -> Decision Tables -> Refresh" instruction elsewhere in this file is correct as written.
  **Do not follow the `standard-DecisionTable` tab, labelled "Lookup Tables", to `/lightning/o/DecisionTable/list`** -
  that is a different surface and not where the refresh lives. A `TabDefinition` row whose name
  matches an sObject is not evidence about a Setup node; the two are unrelated, and treating one as
  a lead for the other turned a missing "s" into a confidently wrong answer here.
- **Setup node names in URLs are worth verifying, not guessing.** Two of the nine links in the setup
  guide were wrong on the first pass, both invented from a plausible pattern:
  `/lightning/setup/PermissionSetLicense/home` (no such node - permission set licences have no tab
  at all and are assigned from a user's detail page, so the link now goes to
  `/lightning/setup/ManageUsers/home`) and the singular decision table one above.

  **All nine were then clicked through in a browser by the user and every one now resolves.** The
  verified set, worth reusing rather than re-deriving:

  | Step                    | Path                                                    |
  | ----------------------- | ------------------------------------------------------- |
  | Permission set licences | `/lightning/setup/ManageUsers/home`                     |
  | Permission sets         | `/lightning/setup/PermSets/home`                        |
  | Custom settings         | `/lightning/setup/CustomSettings/home`                  |
  | Named credentials       | `/lightning/setup/NamedCredential/home`                 |
  | Org-wide email          | `/lightning/setup/OrgWideEmailAddresses/home`           |
  | Experience sites        | `/lightning/setup/SetupNetworks/home`                   |
  | Product object          | `/lightning/setup/ObjectManager/Product2/Details/view`  |
  | Decision tables         | `/lightning/setup/DecisionTables/home`                  |
  | Quote layouts           | `/lightning/setup/ObjectManager/Quote/PageLayouts/view` |

  Nothing here can open a Setup page to check one, so a link is unverified until a human clicks it.
  Say so rather than reporting a link as working.

### The setup guide grew a self-service data loader and self-confirmation - 2026-09-11

Built while the user was live-testing a real install into a fresh org and hit real gaps in the
checklist's own instructions. All deployed and verified live in `RCA_ORG`; 156 Apex tests still pass.

**`DemoProductSeeder.cls` + a "Load Demo Product Data" button on the `productData` step creates the
packaged `Medical_Cart` demo product's org data (`Product2`, `AttributeDefinition`, pricing, catalog
links, component groups - everything item 5 of "What the package will NEVER carry" says can't be
packaged) with one click, instead of an admin running 17 anonymous-Apex scripts by hand.** Built on a
mechanism proven live before writing any of the class: the Tooling API's `executeAnonymous` action,
called through the `Self_Org_API` Named Credential exactly like `ConfiguratorApiService` already
does, run once per script rather than re-implemented as compiled Apex. This reuses the exact,
already-correct `data/demo/avalo-acse/*.apex` script text (renamed to `Medical_Cart`/`MCART`, see
the migration entry above) with nothing to keep in sync by hand, and sidesteps ever needing to
re-derive or re-test 1,500+ lines of setup logic.

- All 17 scripts are concatenated into one static resource (`demoSeedScripts`, `===SEED_STEP===name`
  delimited) in the **proven execution order** - `01` through `15`, then `17`, then `16` (17 must run
  before 16; see the earlier "Order matters" note under Avalo_ACSE). `DemoProductSeeder.getSeedStepNames()`
  /`runSeedStep(name)` are `@AuraEnabled`, called once per script from the LWC in a loop so each is
  its own transaction (its own 120s callout-time budget) rather than one method chaining 17 callouts.
- **Verified the URL-length worry before building anything**, per this file's own "get one real
  signal" rule: the biggest script (`06-size-variants.apex`, ~11KB raw, ~15.7KB URL-encoded) compiled
  and ran fine via a GET-based `executeAnonymous` call. No need for a POST/SOAP fallback.
- **A real bug surfaced live and would have shipped invisibly otherwise: the Tooling API endpoint
  must be pinned to `v67.0`, not the package's own `v64.0`.** `03-bundle.apex` failed to compile only
  at `v64.0` - `Field does not exist: AssignmentType on ProductConfigFlowAssignment` - a field that
  demonstrably exists and works (it is how the rack's own flow assignment was built). Confirmed by
  probing both versions directly: `v64.0` -> `compiled: false`; `v67.0` -> `compiled: true`. Some RCA
  fields simply are not visible to Tooling API compilation at the package's pinned version. Full
  live run afterward: **17/17 succeeded, ~14.4s total** (idempotent - `RCA_ORG` already had this data,
  so this was a true no-op pass, not a first build).
- Each script's own idempotency (every insert guarded by a lookup) is what makes "press the button
  again" safe, and what let the failing run stop cleanly mid-sequence and resume from the top without
  redoing anything already committed.

**"Mark as complete" self-confirmation for the four steps Apex genuinely cannot verify** (Named
Credential secrets, Experience Site publish state beyond Live/not-Live, the Decision Table refresh,
Quote page layout edits - each a Setup-only action that leaves nothing to query). New field
`Configurator_Admin__c.Completed_Manual_Steps__c` (Text 255 - **first attempt at 500 failed the
deploy, standard Text tops out at 255**) stores a comma-separated set of step keys;
`setManualStepComplete(stepKey, completed)` writes it, and `getSetupSteps()` promotes any `manual`
step whose key is stored to a **new, distinct status `confirmed`** ("Marked complete", a light
purple badge) rather than silently reusing `done` (auto-verified, green) - an admin's own say-so and
the platform's own verification must never look identical, or this file's "never falsely report
done" rule is exactly what would quietly get violated. `doneCount`/the progress bar count `confirmed`
toward completion; `VALID_STATUSES` in the Apex test gained the fourth value.

**Every step's `detail` can now be multi-line** (`white-space: pre-line` on `.guide__detail`) -
needed because several of the manual steps turned out to need a real walkthrough, not one sentence:

- **Named Credential step now spells out creating the External Client App**, which nothing before
  this said explicitly: Setup > External Client Apps > New > enable OAuth Settings +
  "Manage user data via APIs (api)" scope > save > Policies tab > enable Client Credentials Flow +
  set Run As > Manage Consumer Details for the Consumer Key/Secret > paste into the External
  Credential's Principal as Client ID/Client Secret.
- **Quote layout step now names the exact quick action and field API names** instead of describing
  them generically: `Quote.Create_Showroom`, the Files related list, `Saved_Configuration__c` (classic
  template only), and `Configured_SKU__c`/`Configuration_Payload__c`/`Configuration_Snapshot_Id__c` on
  both the Quote Line Item and Order Product layouts.
- **Experience Site step is now five numbered actions ending in Publish**, called out as the one most
  often missed - a site left in Preview/Under Construction serves nobody, and the step's own detail
  now says so explicitly when no site is Live yet, rather than leaving "Live" as the only signal.
- **Flow registration step spells out the exact three field values** (`Flow Identifier` must match
  the flow's API name exactly, `Status = Active`, `Default` left unchecked) rather than paraphrasing.

**The packaged Named Credential no longer ships `RCA_ORG`'s own domain.** `Self_Org_API`'s URL is now
the placeholder `https://replace-with-your-domain.my.salesforce.com` in source, with the Named
Credential step's first instruction being to edit it to the installing org's own domain. **This is a
local-file-only change, deliberately never deployed back to `RCA_ORG`** - `RCA_ORG`'s own live copy
still points at its real domain (untouched, since only the source file changed) and must stay that
way for `DemoProductSeeder` and `ConfiguratorApiService`'s self-callouts to keep working here.
**Standing hazard this creates: any future full `force-app` deploy to `RCA_ORG` that includes
`namedCredentials` will silently overwrite the real URL with the placeholder and break every
self-callout.** Exclude `namedCredentials` from routine deploys to `RCA_ORG`, or re-edit the URL
back immediately afterward if one slips through.

**QuoteLineItem and OrderItem page layouts were removed from the package outright, same day, after
the user hit an uninstall failure with them in.** A package that owns a Layout on a STANDARD object
(these two are RCA-native standard objects, unlike `Configurator_Asset__mdt`/`Showroom_Token__c`,
which are wholly ours and keep their layouts) can fail to uninstall cleanly. Only the three fields
on each object ship now (`force-app/main/default/layouts/OrderItem-Order Product Layout.layout-meta.xml`
and `QuoteLineItem-Quote Line Item Layout.layout-meta.xml` deleted from source, nothing else
referenced them); the `quoteLayout` setup-guide step's `why` now says exactly this, and its detail
already named every field/action to add by hand. **Local-source-only change, deliberately not
deployed to `RCA_ORG`** - same posture as the Named Credential placeholder above - so `RCA_ORG`'s own
Quote Line Item/Order Product layouts still show the fields for the live demo; only the next package
build stops carrying the layout metadata. (The first `rm` of those two files silently did not land -
a stale working directory - and was caught only by listing `layouts/` immediately before the 0.1.0.8
build. **List the directory before building, not the shell's exit code.**)

**THE SEED SCRIPTS HARDCODED FIVE `RCA_ORG` RECORD IDS, so the Load Demo Product Data button would
have failed in every org except the one it was built in - found and fixed 2026-09-11 while preparing
0.1.0.8.** `02-products`, `03-bundle`, `05-demo-quote` and `06-size-variants` carried literal Ids for
the Standard Price Book, the "One Time" `ProductSellingModel`, the Hardware Catalog `ProductCatalog`,
the "Bundle to Bundle Component Relationship" `ProductRelationshipType` and the
`X3D_Configurator_Product_Config_Clone` `ProductConfigurationFlow` row. All five are now looked up by
their stable properties (`IsStandard = TRUE`, `SellingModelType = 'OneTime' AND Status = 'Active'`,
catalog by name then any catalog, relationship type by name, flow by `FlowIdentifier`), and the
first three are CREATED when absent (an inactive standard price book is activated; a missing
selling model and catalog are inserted). The two that cannot sensibly be created throw a
`HandledException` naming the fix - the flow one says to complete the "Register the cloned
configurator flow" step first, which is why that step sits before Load Demo Product Data. Verified
by grepping the regenerated resource for any `'...hg...'` Id literal (zero) and by re-running all 17
steps through `DemoProductSeeder` in `RCA_ORG` (17/17 OK - the lookups resolve to the same records
the literals named). `scripts/tools/build-seed-resource.mjs` is now in the repo and is the ONLY way
to regenerate `staticresources/demoSeedScripts.txt` - edit the `data/demo/avalo-acse/*.apex` source,
run it, deploy the resource. **Rule for every future seed script: no record Id literals, ever - look
up by a property that is the same in every org.**

**Setup-guide order changed in the same pass: the Showroom base-URL step now comes AFTER the
Experience site step** (was 3rd, now 6th; Named Credential/email/site moved up one each). It asks
for the site's domain, which does not exist until the site is published - an admin following the
page top to bottom hit it before they could answer it. Its detail now also says exactly what to
paste (`https://<x>.my.site.com`, no `/showroom`, no trailing slash - the path is appended in code).
The site walkthrough grew to seven concrete actions (enable Digital Experiences, LWR "Build Your
Own" template with path `showroom`, drag the "Virtual Showroom" component onto Home, tick "Public
can access the site", assign `Showroom_Guest` via the Guest User Profile > View Users route,
Publish, note the URL). The decision-table and layout steps are numbered click paths now too, and
the Named Credential step names Setup > My Domain as where the URL comes from. All of this is text
in `ConfiguratorSetupService.cls`; `ConfiguratorSetupServiceTest` (8 tests) still passes because it
asserts keys, count and 1..n numbering, not a specific order.

### The setup guide's second live-install round - 2026-09-11, from the user's own test in a fresh org

The user installed 0.1.0.8 into a separate Developer Edition org with RCA (`RCA_DEV_ED` in their VS
Code) and followed the page blind. Everything below came from what actually stopped them.

**THE PACKAGED EXTERNAL CREDENTIAL ALSO LEAKED `RCA_ORG`'s DOMAIN, in a second place.** The Named
Credential's URL had been placeholdered on 2026-09-11, but `Self_Org_API.externalCredential-meta.xml`
carries an `AuthProviderUrl` parameter - the OAuth token endpoint - and it still read
`https://ipt-dev-ed.develop.my.salesforce.com/services/oauth2/token`. An installing org's client id
was therefore being sent to `RCA_ORG`'s token endpoint. Now the same placeholder
(`https://replace-with-your-domain.my.salesforce.com/services/oauth2/token`), same posture: **local
source only, never deployed to `RCA_ORG`**, and the setup step tells the admin to set it (the UI
field is "Identity Provider URL"). **Exclude `externalCredentials/` from routine `RCA_ORG` deploys
exactly like `namedCredentials/`** - a full `force-app` deploy would break every self-callout here.

**PRINCIPAL ACCESS WAS MISSING FROM THE PACKAGE ENTIRELY.** An External Credential's named principal
is usable only by users granted it through a permission set (or profile) - the "Principal Access"
section on the External Credential page reads _"You don't have anything associated with this
principal"_ otherwise, and a callout fails for that user. In `RCA_ORG` the grant lived on the
admin's profile, so it never appeared in source. `Configurator_User` now carries
`<externalCredentialPrincipalAccesses>` for `Self_Org_API-Self_Org_API_Principal` (format is
`<ExternalCredential DeveloperName>-<principal parameterName>`), placed between `classAccesses` and
`fieldPermissions` per the contiguous-element rule. Deploys to `RCA_ORG` cleanly because the principal
exists there.

**"invalid_grant - no client credentials user enabled"** is the token endpoint saying the External
Client App's **Policies tab** does not have Client Credentials Flow enabled with a Run As user. The
Settings-tab checkbox under Flow Enablement only _permits_ the flow; the Policies tab is where it is
switched on and given its user. The user caught that the step text conflated the two; it now
describes both, in order, and names this error message against the Policies step.

**The page has a "Test callout" button now** (`ConfiguratorSetupService.testCallout`): one GET to
`/services/data/v64.0/limits/` through the Named Credential, which exercises the NC URL, the
External Credential's token endpoint, the principal's secret, the ECA policy and the running user's
principal access in a single request. Success records the step as `confirmed`; failure returns the
platform's own message verbatim. This replaces "Mark as complete" on that step - a credential step
that can be proven should never be self-attested. Verified live in `RCA_ORG` (`Callout succeeded`),
then un-marked so the org's own checklist was left as found. Two mocked tests cover both branches.

**The page is TWO TABS now, at the user's request: Automatic (steps the page performs or verifies
with a button) and Manual (Setup clicks only), each numbered from 1.** `SetupStep.isManual` decides
the tab; `SetupStep.walkthrough` (`List<String>`) replaced the `\n`-joined detail text and renders
as a numbered list with circled numbers; `SetupStep.dependsOn` renders as an amber "Needs first"
chip on the three steps that cross tabs (base URL needs the published site; demo data needs the
registered flow and the credentials; pricing refresh needs the demo data). The header says the order
plainly: Automatic 1-4, then all of Manual, then Automatic 5-6. `ConfiguratorSetupServiceTest`'s
numbering assertion is now per tab.

Automatic: 1 licences, 2 permission set, 3 flow registration, 4 Document Builder, 5 base URL,
6 Load Demo Product Data. Manual: 1 callout credentials, 2 org-wide email, 3 Experience site,
4 pricing refresh, 5 layouts.

**Flow registration stays BEFORE Load Demo Product Data, and the user's instinct that it should be
the other way round is worth answering in the step text (it is now).** The registration record
(`ProductConfigurationFlow`) says "this flow exists"; the product-to-flow assignment
(`ProductConfigFlowAssignment`) is created BY the loader (`03-bundle`) and must point at the
registration record - the loader throws a named `HandledException` if it is missing. So: register,
then load. The pricing refresh, by contrast, must come AFTER the load, or it has nothing to pick up -
its `dependsOn` says so.

**Experience-site wording is now the exact UI text from the user's screenshots:** Settings > General

> "Public Access: Guest users can see and interact with the site without logging in"; the "Guest
> User Profile" section links to "Virtual Showroom Profile"; the guest user is "Virtual Showroom Site
> Guest User"; the permission set's LABEL is **"Virtual Showroom Guest"** (API name `Showroom_Guest` -
> the page had said "Showroom Guest", which does not appear in the picker). The Publish dialog itself
> shows the site address (`https://<x>.my.site.com/showroom`), so the step tells the admin to copy it
> from there rather than hunting for it afterwards.

**THE PRICING REFRESH HAS A ONE-BUTTON ROUTE: Setup > Salesforce Pricing Setup
(`/lightning/setup/CorePricingSetup/home`, under Feature Settings > Salesforce Pricing) > "Sync
Pricing Data" > Sync.** Confirmed by the user's screenshot of a fresh Developer Edition org with
RCA. It syncs every pricing decision table at once, so it replaces hunting for
`Price_Book_Entry_Decision_Table_v2` by name - the setup guide's Manual step 4 now links there
first and keeps the per-table Refresh as the fallback. Every "Setup -> Decision Tables -> Refresh"
instruction elsewhere in this file still works; this is simply the shorter way.

### The flow is `X3D_Configurator_Product_Config` now, and registration is one click - 2026-09-11

**Renamed from `X3D_Configurator_Product_Config_Clone` at the user's request.** Every mention of
the `_Clone` name earlier in this file is historical; the flow's API name and label
("3D Configurator - Product Config") no longer carry the word. Not a rename in place - a Flow's
API name is its file name, so it was copy-with-new-name + delete-old, in this order in `RCA_ORG`:

1. Deploy the new flow (Active).
2. **`ProductConfigurationFlow.FlowIdentifier` IS updateable** - the existing registration record was
   repointed in place and its 7 `ProductConfigFlowAssignment` rows needed no change.
3. Delete the old flow. **`sf project delete source -m Flow:...` fails with "insufficient access
   rights on cross-reference id" even after deactivation** (the definition had 30 versions, all
   Obsolete). What works: deactivate via Tooling `PATCH FlowDefinition {Metadata:{activeVersionNumber:0}}`,
   then `sf data delete record --use-tooling-api -s Flow -i <id>` for every version - the
   FlowDefinition disappears with the last one. (`sf api request rest --method DELETE` in CLI 2.104
   refuses without a body; use `data delete record`.) Side effect worth knowing: the obsolete
   versions that pinned `product3dViewer`'s deprecated `nativeContextId` targetConfig property
   (see the trap about removing a targetConfig property) are gone, so that property can now be
   removed if anyone wants to.

**The registration record is created by the page now.** The user asked the obvious question -
_"can't you create it, you already know the flow API name?"_ - and the earlier reason not to
("required fields not known well enough") was wrong: a probe insert with only `FlowIdentifier` and
`Status` failed solely with _"Wrong Flow API Name entered as input, or Flow API is not in Active
status"_ for a made-up name, i.e. those two fields are all it validates. `applyFlowActivation()`
inserts the record when none exists (button label "Register") and activates an inactive one
otherwise; `03-bundle.apex` creates it too if the loader runs first. The seed resource and
`data/demo/avalo-medical/05-flow-assignment.apex` reference the new name.

**A package UPGRADE from 0.1.0.10 or earlier removes the old flow and leaves the target org's
`ProductConfigurationFlow` record pointing at a name that no longer exists.** The setup page's
Automatic step 3 goes back to "Register" and one click fixes it; the loader's flow assignment
rows follow the record, so nothing else needs redoing.

### Resetting an install-test org: uninstall removes NO data, and lifecycle assets are undeletable - 2026-09-13

A package uninstall leaves every record the Load Demo Product Data button created (they are standard
RCA objects, not package components), so re-testing the loader in `RCA_DEV_ED` needed an explicit
teardown. Done once by anonymous Apex, in this order, and it is the order to reuse: Order (set
`Status = 'Draft'` first - an Activated order refuses `delete`) -> `QuoteLineItemAttribute` via
`Database.deleteImmediate` -> the quote's `ContentDocument`s -> Quote -> Opportunity ->
`ProductConfigFlowAssignment` -> `ProductRelatedComponent` -> `ProductComponentGroup` ->
`ProductAttributeDefinition` -> `ProductClassificationAttr` -> `ProductCategoryProduct` -> category ->
`PricebookEntry` -> `ProductSellingModelOption` -> `Product2` -> `ProductClassification` ->
`AttributeDefinition` -> `AttributePicklistValue` -> `AttributePicklist`. 19 products, 8 attributes,
41 values, 5 classifications, 7 groups gone; verified by re-querying every type.

**An `Asset` with `HasLifecycleManagement = true` cannot be deleted** (`CANNOT_DELETE_MANAGED_OBJECT`,
"You can't delete assets that have Lifecycle Management") and the flag is neither createable nor
updateable, so once a demo quote has been converted to an order and its assets minted, those 15
assets and the `Medical Cart Demo Account` that owns them are permanent - deleting the account would
cascade into them and fail too. **Deleting the `Product2` rows still succeeds** with assets pointing
at them (the asset's product lookup is simply cleared), so the assets do not block a re-run of the
loader; `05-demo-quote` finds the account by name and reuses it.

### The two tabs are GONE again, and the instructions are structured now - 2026-09-12

**The user rejected the Automatic/Manual split after one install with it:** _"ordering of steps got
affected like after 4 auto steps navigate to manual first, that's not good UI."_ Correct - the tabs
had forced a "do 1-4 here, then the other tab, then 5-6" dance that a single ordered list never
needs. Back to ONE list of 11, in dependency order (licences, permission set, callout credentials,
org-wide email, Experience site, base URL, flow registration, demo data, pricing sync, layouts,
Document Builder), so each step needs only the ones above it. `isManual` and `dependsOn` are deleted
from `SetupStep`; the test asserts plain 1..n numbering again.

**Instructions are `Instruction { path, text }` now, not strings with `>` in them.** The user's
words: _"what are these angular brackets, doesn't look good at all."_ `path` is the Setup location as
a `/`-separated breadcrumb ("Setup / Named Credentials / External Credentials / Self Org API /
Edit"), which the LWC renders as a row of small chips joined by `›`; `text` is the plain-English
action taken there. `SetupStep.tell(path, text)` is the helper; a blank path means "on this page".
The test now fails any instruction containing `>`. The CSS was rewritten as a proper card design
(design tokens on `:host`, breadcrumb chips, the walkthrough on its own tinted panel).

**`remoteSiteSettings/Self_Org_API` was STILL IN THE PACKAGE and is why the install dialog asked to
"Approve Third-Party Access" for `ipt-dev-ed.develop.my.salesforce.com` even after both credential
URLs were placeholdered.** This file had recorded it as "unused now that the Named Credential exists

- harmless, not yet removed" since Gate 4; harmless in `RCA_ORG`, but it is the third place the
  packaging org's domain leaked. Deleted from `RCA_ORG` and from source, and the self-callout was
  re-proven immediately afterwards (`Test callout` green) - a Named Credential callout needs no Remote
  Site Setting. **Grep `force-app` for the org's domain before every build.**

### THE PACKAGE IS BUILT FROM LOCAL SOURCE, AND LOCAL HAD DRIFTED FROM THE ORG - caught by the user 2026-09-11

`RCA_ORG` has no source tracking, so anything changed in its Setup UI never reaches `force-app` unless
someone retrieves it - and `sf package version create` reads `force-app`, not the org. The user
noticed the installed package carried an older quick action than the org. A full audit
(`sf org list metadata` per type, filtered to `lastModifiedDate` after the last retrieve on
2026-09-08 15:42Z, then byte-diffing every packaged UI component against a fresh retrieve) found
exactly one real drift: **the Quote quick action is `Quote.Create_Showroom_Link`, label "Create
Showroom Link", in the org** - the user renamed it there on 2026-09-05 after this file recorded it
as `Quote.Create_Showroom` / "Create Showroom", and the org's Quote layout references the `_Link`
name. Local now holds the org's file verbatim (no `<height>`; the 560 the local copy carried was
never in the org). `ConfiguratorSetupService`'s layout step and `build_doc.py` say "Create Showroom
Link". Flexipages, the two packaged layouts, the app and the flow were identical (tab motif and two
app default flags differ only in retrieve verbosity).

**Rule from this: before ANY package build, run the modified-since audit against `RCA_ORG` and
retrieve whatever a human touched.** A version number alone proves nothing about currency.

**A package always ships a flow as version 1.** `RCA_ORG` had reached version 30 of the old flow;
an installed copy showing "Version 1" is not evidence of stale content.

### What the package will NEVER carry — this list IS the install guide

1. **Named Credential / External Credential / External Client App secrets.** The three components
   themselves were retrieved into `force-app` on 2026-09-08 (they had never been in source control
   at all), so the _shape_ now ships. The Consumer Secret and Client Secret are UI-only and
   encrypted at rest, so every installing org still needs the manual OAuth walkthrough in
   `docs/spike-bridge-business-api.md`.
2. **The Experience Cloud site.** `Network:Virtual Showroom` and `CustomSite:Virtual_Showroom` are
   retrievable, but site creation plus assigning `Showroom_Guest` to the guest user is manual.
3. **`Configurator_Admin__c` values** (`Showroom_Base_URL__c`, expiry) — custom setting _records_.
4. **Org-Wide Email Address**, verified and "Allow All Profiles", or passcode email fails silently.
5. **All RCA product data** — `Product2`, `ProductComponentGroup`, `ProductRelatedComponent`,
   `AttributeDefinition`, `AttributePicklistValue`, `PricebookEntry`, `ProductSellingModelOption`,
   `ProductCategoryProduct`, `ProductClassification`, `ProductConfigFlowAssignment`. These are
   records on standard objects, not metadata, and can never be packaged. **This is the honest
   answer to the lead's "products to bahut saare honge"**: the package ships the engine; every
   product is always a data-loading job, which is what `data/demo/*/*.apex` already is and what
   `docs/3D-Configurator-Handbook.docx` Part 2 exists to describe.
6. **Decision Table refresh** — UI-only, re-probed and confirmed 404 on every REST route.
7. **The classic Quote Template**, if used instead of the Document Builder FlexiPage.
8. **The Quote Line Item and Order Product page layouts.** A package owning a Layout on a standard
   object (these two are RCA-native, unlike our own `Configurator_Asset__mdt`/`Showroom_Token__c`)
   can fail to uninstall cleanly - hit live 2026-09-11. Only the three fields on each object ship;
   the layout edit is always manual, and the `quoteLayout` setup-guide step names every field.

### Traps hit while packaging

- **`sf package create` rewrites `sfdx-project.json` and sets `"default": false`** on the path it
  just packaged, leaving the project with no default package directory — which breaks ordinary
  `sf project deploy start`. Set it back to `true` after creating a package.
- **Settings metadata cannot live in a package directory.** `force-app/main/default/settings/` was
  moved to `reference/settings/` before the first build.
- **The Bash tool cannot invoke `sf` with long quoted arguments** in this environment (`'C:\Program'
is not recognized`) — the CLI is a `.cmd` shim and the path with a space breaks resolution. Use
  the PowerShell tool for every `sf` command that carries quoted arguments; short ones happen to
  work in Bash, which makes this look intermittent.
- **A "local" External Client App cannot be installed from a package.**
  `ExternalClientApplication(Self_Org_Client)` was retrieved into `force-app` on 2026-09-08 on the
  reasoning that shipping the shell saves an admin some setup — and the install rejects it outright:
  _"You can't install a local external client application, only a packageable external client
  application."_ An ECA has a distinct packageable variant that has to be created as such; a
  retrieved local one is not convertible by moving the file. Moved to `reference/externalClientApps/`
  and left as a manual post-install step, which it always was in practice since the Consumer Secret
  cannot be packaged anyway. `NamedCredential` and `ExternalCredential` were kept in the package.
- **An install aborts on its FIRST blocking component, so one error does not mean one problem.**
  The first shape-org install reported only the FlexiPage; the second, only the ECA. To see every
  failing component at once, `sf project deploy start --source-dir force-app` into the target org
  instead — it reports the full per-component list in one pass, which is how the RCA dependency
  table above was built.

- **`Position__c` places a part's BASE CENTRE, not its origin — and this file said otherwise.**
  The note under the Kenney findings ("An `Attach_Offset__c` positions the model's ORIGIN") was
  true of an earlier implementation and is now **wrong**. `product3dViewer.placeAt()` rotates the
  object, measures its bounding box, and subtracts `(x centre, y min, z centre)` — so the authored
  value is where the part's **footprint centre and underside** land, measured _after_ rotation.
  Authoring 22 ACSE positions against the old note put every part half a width inside the cart.
  Practical consequence: a right-panel part of width `w` sits at `x = panelX + w/2`, **not** at
  `panelX`; and `y` is simply the height you want the part to rest at, which is much easier to
  author. The corollary is that a 180° Y rotation does not move a part at all — it only changes
  which way it faces — because the box centre is placed regardless.
  `scripts/tools/verify-acse-placement.mjs` encodes this maths; run it after authoring positions
  rather than deploying and eyeballing.
- **RCA ANNOUNCES A DRILL-DOWN ON THE CHANNEL WITH `action: "navigate"` — captured live
  2026-09-06. This is a THIRD message action; the viewer had been discarding it.**

  ```jsonc
  { "action": "navigate", "type": "configure", "key": [rootLineId, componentLineId] }  // entering
  { "action": "navigate", "type": "done" }                                             // leaving
  ```

  `applyChannelMessage` early-returned on anything that was not `valueChanged`, so both were
  thrown away. It now sets `drilledIntoLineId` from them, `publishOptionChange` refuses while it
  is set, and the panel says so. **Confirmed fixed live** by the full failing sequence: drill in →
  `drilledIntoLineId` set and the notice shows → click a dot → our own message, nothing published,
  no RCA dialog → Save → `navigate/done` clears it → dots work again. Leaving also clears
  `errorMessage`, or the refusal notice stays on screen describing a state the user has left.

  **How much was wasted looking in the wrong place:** three separate theories were built and
  deployed — a mixed `[0QL, ref_]` key, `rootProductId` following the context, and a line re-key on
  attribute change — all wrong. What proved them wrong, and then found the real answer, was
  logging the raw messages RECEIVED on the channel. **Log the channel BEFORE theorising about
  it.** The project's own rule ("capture the real message from RCA's own panel and mirror it")
  had only ever been applied to what we PUBLISH; the receive direction had never been looked at,
  and the answer was sitting in it.

  Also confirmed by that capture, and worth knowing:
  - **Our own published messages echo straight back to us** — the log shows our `isSelected`
    publish arriving as a received message. So `applySelectionFromChannel` acts on our own click,
    not on RCA's confirmation. Harmless while RCA accepts, but it means a REJECTED change leaves
    the viewer and RCA disagreeing, which is the "have to click several times" symptom. Not fixed;
    the proper fix is to re-sync from `salesTransactionItems` after a publish rather than trust
    the echo.
  - **Line ids are stable across a drill-down and attribute change** — the component keeps the
    same `ref_` through add → configure → change size → save. Any future "stale id" theory has to
    account for that.
  - `{}` empty messages arrive on the channel routinely; ignore them.

- **SUPERSEDED by the entry above — the drill-down is NOT detectable from any flow input.**

  Clicking Configure on a _component_ (the pencil beside a selected component) switches the whole
  configurator to that child product: the breadcrumb gains a second level ("Avalo ACSE High Cart ›
  Storage Bin") and **the option-group tabs disappear**, because the child has no component groups
  of its own. That disappearance is native RCA behaviour, not a bug.

  `startConfiguration()` is guarded by `if (this.configStarted) return`, so it runs **once**. The
  scene therefore stays on the bundle while RCA is scoped to the child, and any selection published
  from a dot names the BUNDLE's `ProductRelatedComponent`s — which the Data Manager, scoped
  elsewhere, cannot resolve. Hence the ref_ error.

  **The user's own test matrix is what isolated it**, and it is the model for diagnosing this class
  of problem: dots only → fine; RCA checkboxes only → fine; mixing the two → fine; **drill into a
  component, change its attribute, then click a dot → error every time.** Three controls and one
  variable beat every theory tried before it, including two of mine.

  Detection was attempted via **`rootProductId`**, on the reasoning that it is a Data Manager
  OUTPUT and so tracks the context (`transactionLineId` cannot serve — it comes from
  `configuratorContext`, a launch-time flow variable fixed for the life of the screen). An
  `isOutOfContext` getter compared the live `rootProductId` against a `configuredProductId`
  recorded when the scene was built.

  **IT DOES NOT REPUBLISH ON DRILL-DOWN — settled, so rule it out permanently.** That was the
  unconfirmed inference this entry was built on (drawn from the option-group tabs disappearing,
  which proves only that the Data Manager's context moved, not that any output changed). Live, the
  notice never appeared and the ref_ error still fired. **`isOutOfContext` and `configuredProductId`
  were deleted** along with the diagnostic scaffolding — do not go looking for them in
  `product3dViewer.js`. The real signal was the `navigate` message, in the entry above.

- **THE 3-4s LAG ON AN ATTRIBUTE CHANGE IS RCA'S, NOT OURS — measured 2026-09-06.** User-reported
  as intermittent "Processing…" of 3-4 seconds. Timed `configure` against the demo quote, three
  runs each, pure server-side with no browser involved:

  | `configuratorOptions`                          | ms                   |
  | ---------------------------------------------- | -------------------- |
  | `executePricing` + `executeConfigurationRules` | **2512, 2264, 2967** |
  | rules only                                     | 1084, 938, 894       |
  | neither                                        | 1196, 1584, 1486     |

  So the platform's own round trip is **2.3-3.0s, of which ~1.5s is the pricing pass**, with ~30%
  run-to-run variance — which is why it feels intermittent. The viewer makes **no callout at all**
  on an attribute change (it updates local state and repaints or rebuilds from cached GLBs), so
  none of this is ours. **Do not go looking in the LWC for it again.**

  The native lever is the **Instant Pricing** toggle in `S01_ConfigHeader`, which is exactly the
  ~1.5s difference above. This is also a Developer Edition org on shared infrastructure. Quote
  these numbers rather than re-measuring; re-measure only if the shape of the transaction changes
  materially.

- **A rebuild is now decided by the CHANGED attribute, not by any active one — 2026-09-06.** The
  old test was `hasAttributeAssetOverride() || renderedWithAssetOverride`, i.e. "does _any_ value
  currently in force carry an asset". Once a model-swapping component (a bin, a tilt unit) was on
  the configuration that was permanently true, so every unrelated change — a colour, a lock type —
  paid for a full scene rebuild it could not possibly need. `attributeAffectsGeometry(attributeId)`
  now asks whether ANY VALUE of the attribute that actually changed carries `assetUrl`,
  `attachOffset` or `attachRotation`. Asked of the attribute rather than of the new value on
  purpose: clearing an override has to rebuild exactly as much as setting one. Both old helpers
  were deleted — they became write-only, and this file's own warning about orphaned `this.*`
  references applies.

  Not the cause of the lag above, and not claimed as a visible speed-up: it removes wasted local
  work on cached assets, worth a few hundred ms at most.

- **TRIED AND REMOVED 2026-09-06 — an in-viewer "variant strip" of dropdowns for selected
  components. Do not rebuild it.** Built at the user's request to save the two clicks of drilling
  into a component in RCA's own panel: a dropdown per already-selected component that owns a
  picklist attribute, publishing `AttributeField` on the channel. **It rendered nothing live** and
  was removed the same session rather than debugged, on the user's explicit call and the right
  one: _"let's not make it more customized we have to use the rca native things as much as we
  can."_ The native drill-down (component tile → Attributes) already does this correctly and is
  what a rep trained on RCA will look for.

  Two things worth keeping from it if this is ever revisited:
  - **The data was verifiably present** — `configure` returns each component's attributes under
    `catalogProducts[0].productComponentGroups[].components[].attributeCategories[]`, confirmed by
    direct REST probe. So the failure was in the LWC's join or render, not in the payload.
  - **The publish shape was never verified.** It used
    `{ key: [componentLineId], field: "AttributeField", attributeId, value }`, extrapolated from a
    captured BUNDLE-line attribute message whose `key` was a single element. Nothing proved a
    component attribute keys the same way. Capture RCA's own message from the drill-down before
    trusting it — the standing rule about never inventing channel payloads applies.

  **The general principle the user set, which should govern future feature calls:** if RCA already
  does it natively, use RCA's version even when ours would be one click shorter. The custom
  surface stays the 3D canvas and its hotspots; everything else is native.

- **A COMPONENT THAT OWNS AN ATTRIBUTE MUST BE `ConfigureDuringSale = 'Allowed'`, or its picklist
  is READ-ONLY at run time.** Found 2026-09-06: after moving the size attributes onto their
  components, the attribute appeared correctly but its dropdown was greyed out and unchangeable.
  `IsReadOnly` and `IsHidden` were `false` on every `ProductAttributeDefinition` and
  `ProductClassificationAttr`, so none of those was the cause. The docs state it plainly:

  > "For **static** products, you can't add or remove child products, alter product quantities, or
  > **configure product attributes at run time**. For **configurable** products, you can ...
  > configure product attributes at run time."

  Every component here was created `NotAllowed` — correct while none of them had attributes, and
  the rack's `M-CMP`/`M-PWR`/`M-CAP` are still rightly `NotAllowed`. The moment a component carries
  an attribute a rep must be able to change, it becomes a **configurable simple product**, which
  the docs explicitly list as a legal child of a configurable bundle. `ACSE-BIN`, `ACSE-TILT` and
  `ACSE-SHELF` are now `Allowed`. Repair script:
  `data/demo/avalo-acse/09-configurable-components.apex`, generic — it makes configurable any
  active product that carries an active `ProductAttributeDefinition`, and leaves attribute-free
  components static.

  Related, from the same doc page and worth knowing before it bites: **`QuantityScaleMethod =
'Constant'` makes a component's QUANTITY read-only in the cart** ("To enable edits, change the
  scaling method to None or Proportional"). The setup scripts pass `'Constant'`, but the platform
  normalises it to null whenever `IsQuantityEditable` is true, so nothing needed unlocking — check
  it rather than assume if a quantity box is ever mysteriously frozen.

- **AN ATTRIBUTE BELONGS TO THE PRODUCT IT DESCRIBES — put a COMPONENT's attribute on the
  COMPONENT, not on the bundle.** Corrected 2026-09-06 after the user asked why "Storage Bin Size:
  Medium" showed on a cart with no storage bin on it: _"if I didn't add that product then adding
  their default value means nothing right?"_ Exactly right. The three size attributes had been put
  on the bundle's classification, which makes them attributes OF THE CART, so they showed
  unconditionally. RCA instantiates an attribute per quote line, so a component's attribute
  appears on the component's own line — that is what the **pencil icon beside a selected component
  in RCA's option group** edits. Confirmed live: with each size attribute moved to its own
  component, `configure` returns the three cart attributes under
  `catalogProducts[0].attributeCategories` and each size attribute under
  `catalogProducts[0].productComponentGroups[].components[].attributeCategories` instead.

  **This does NOT contradict the "only the bundle parent may carry the classification" trap** —
  read that one carefully. It is about components _sharing the parent's_ classification, which
  copies every parent attribute onto every component line. Giving a component **its own**
  classification holding only its own attribute is the intended model. Each of `ACSE-BIN`,
  `ACSE-TILT`, `ACSE-SHELF` now has one.

  Two consequences in `configuratorBridge`, both of which were silent bugs the moment the
  attributes moved:
  - `extractAttributeValues` read the ROOT line only, so a saved component attribute (a bin's
    size) was lost on reopen. It now reads the bundle line **and** its component lines.
  - `extractAttributeDefaults` takes `rootLineId` and defaults a component's attribute **only when
    that component is on the configuration** — otherwise the viewer's own header would repeat the
    same wart the data fix removed from RCA's panel.

  Rule of thumb: if the attribute would be meaningless when a component is absent, it belongs to
  that component. Cart-level things (lock type, casters, divider colour) stay on the bundle.

- **AN ATTRIBUTE DEFAULT ONLY APPEARS IF `ProductAttributeDefinition.DefaultValue` IS SET.
  `AttributePicklistValue.IsDefault` does NOT do it, and neither does
  `ProductClassificationAttr.DefaultValue`.** Found 2026-09-06 from a user report that every
  picklist attribute rendered BLANK on first Configure until a value was picked by hand — on
  `Avalo_ACSE`, `Sample_Workstation` and `Sample_Tower` alike, i.e. every product this project has
  ever built. There are **four** places a default can be written and only the product-level one is
  instantiated onto the line:

  | Field                                     | Populated on our products? | Makes the default show? |
  | ----------------------------------------- | -------------------------- | ----------------------- |
  | `AttributePicklistValue.IsDefault`        | yes                        | **no**                  |
  | `AttributeDefinition.DefaultValue`        | yes (WS/rack)              | **no**                  |
  | `ProductClassificationAttr.DefaultValue`  | yes (WS/rack)              | **no**                  |
  | `ProductAttributeDefinition.DefaultValue` | **no**                     | **YES**                 |

  The evidence was the org's own stock products: `LP001`, `MO001`, `CS001`, `SP001` all carry
  `ProductAttributeDefinition.DefaultValue` (`RAM 32GB`, `i5-CPU 4.4GHz`, …) and behave correctly,
  while ours carried it nowhere. The workstation had had the classification-level default since
  Gate 5.5 and still showed blank, which rules that level out on its own. Repair script:
  `data/demo/avalo-acse/07-attribute-defaults.apex` — deliberately generic, it fills any blank
  product-level default from whichever level states one, so it repairs every family at once and
  names no product (invariant 3).

  **The value must name an ACTIVE picklist value.** Writing one that names a `Draft` value is
  rejected with _"Provided default value for picklist data type is either invalid or an inactive
  attribute picklist value"_ — and since most of this org's pre-existing picklist values are Draft
  (see the Draft-default trap), a naive pass over every attribute rolls the whole script back. Take
  the default only from `Status = 'Active'` values and use `Database.update(list, false)`.

  **Setting it is necessary but NOT sufficient for rendering.** `configure` then returns
  `defaultValue` on the catalog attribute — but `value` stays null and **no
  `SalesTransactionItemAttribute` row is created until the rep picks something**, so
  `extractAttributeValues` still finds nothing. `configuratorBridge.extractAttributeDefaults()`
  reads `catalogProducts[].attributeCategories[].attributes[]` (`id` is the AttributeDefinition Id,
  `defaultValue` is the text, `attributePicklist.values[].id` is the `0v6` Id to resolve it to) and
  `product3dViewer` merges it as the BOTTOM layer under persisted and channel values. Order is
  default → persisted → channel; anything else loses a real user change.

- **`AttributePicklist.DataType` has no `Picklist` value, and `DisplayType` has no `Picklist`
  either.** Two separate rejections while creating attributes for a new product.
  `AttributePicklist.DataType` types the VALUES in the list — `Boolean | Date | Datetime | Number |
Text | Currency | Percent` — so a picklist of labels is **`Text`**. Its sibling
  `AttributeDefinition.DataType` _does_ have `Picklist`, which is what makes the mistake natural.
  `ProductClassificationAttr.DisplayType` / `ProductAttributeDefinition.DisplayType` are
  `ComboBox | Text | RadioButton | CheckBox | Toggle | Number | Date | Datetime | Slider` — a
  dropdown is **`ComboBox`**. Both fail with `INVALID_OR_NULL_FOR_RESTRICTED_PICKLIST` naming only
  the field, not the valid values.
- **`ProductComponentGroup.Code` is unique ORG-WIDE**, like `AttributePicklistValue.Code`. A second
  bundle with an "Accessories" group fails with `DUPLICATE_VALUE ... Code duplicates value on
record with id`, which reads like a bug in your own loop. Family-prefix every group code
  (`ACSE_ACCESSORIES`); the **Name** can still be the plain word, and should be, since it has to
  match `Step_Key__c`.
- **`Quote.AccountId` is not writeable and `QuoteLineItem.ProductSellingModelId` is not either.**
  A quote gets its account from an **Opportunity**, so a scripted demo quote needs
  Account → Opportunity → Quote, not Account → Quote. The selling model is derived from the
  product's `ProductSellingModelOption`; setting it explicitly is a compile error, even though the
  same value IS settable as `ProductSellingModel` inside an `add-nodes` payload.
- **Anonymous Apex cannot do DML then a callout in one script** — `System.CalloutException: You
have uncommitted work pending`. Since anonymous Apex also rolls back entirely on an uncaught
  exception, the failed script leaves nothing behind and the fix is simply to split it: one script
  that writes, a second that calls out.
- **There is no Connect API to refresh a Decision Table — re-probed 2026-09-05 and confirmed.**
  `POST /connect/decision-tables/{id}/refresh` and
  `POST /connect/business-rules/decision-tables/{id}/refresh` both return `404 NOT_FOUND` against a
  real, Active `DecisionTable` Id. So the "new products need a manual refresh" step really is
  UI-only; don't spend time looking for a route again.
- **A deploy NEVER deletes org records the payload omits — CMDT migrations leave orphans.** After
  the placement split, six `Configurator_Style_Rule` records whose files no longer existed locally
  were still live in the org, and since Apex had stopped reading their coordinate fields they
  contributed six EMPTY style entries: "Corner Desk" reported 13 styles instead of 7. Harmless
  looking, invisible in the UI, and pure corruption of the style list. **After any migration that
  moves records between metadata types, query the old type for rows the new model no longer
  produces and delete them explicitly** (`sf project delete source -m "CustomMetadata:Type.Record"`).
  Deleting the now-unused FIELDS is a separate step again — deploying an object without a field
  does not drop that field from the org.
- **`<value` is a prefix of `<values`, and a regex that ignores this silently mangles CMDT XML.**
  Cost three wrong parses while writing `scripts/tools/split-placement-metadata.mjs`. A pattern
  like `<value[^>]*>` happily matches the block's own opening `<values>` tag and then captures
  every field after it as one string, so the first field of a record swallows the whole record.
  Use `<value(?:\s[^>]*)?>`. Two related shapes in the same file: a retrieved record writes nulls
  as a self-closing `<value xsi:nil="true"/>` with **no** closing tag, so isolate each
  `<values>…</values>` block first and parse within it, or a single pattern runs on to the next
  block's `</value>` and pairs a field with a different field's value; and the `xsi:type` must be
  read from the captured attribute string, since an optional inline group beside a lazy `[^>]*?`
  prefers to capture nothing and reads every value as a string — which turned `Is_Frame__c` into
  the STRING `"false"` and silently unset the base product on every record.
- **PowerShell unrolls a single-element array of arrays, and `$pair[0]` then indexes a STRING.**
  `@(@("old","new"))` collapses to `@("old","new")`, so a `foreach ($pair in ...)` loop iterated
  over the two strings and `$text.Replace($pair[0], $pair[1])` became `Replace("D","e")` — a
  global single-character substitution that corrupted six files at once (every `t` became `h` in
  one of them). Wrap with a leading comma (`,@("old","new")`) or use an explicit
  `[System.Collections.ArrayList]`, and prefer the Edit tool over shell string surgery on source
  files. Recovery was `sf project retrieve start`, which also **strips XML comments** — the
  retrieved `Configurator_Admin__c` came back without its explanatory comment block.
- **`Get-Content -Raw` + `Set-Content` DESTROYS every non-ASCII character in a source file, and
  this trap was already written down when it was walked into again on 2026-09-05.** A bulk
  find-and-replace across six files ran `Get-Content -Raw` (which decodes as ANSI, not UTF-8) then
  `Set-Content -Encoding utf8` (which re-encodes AND prepends a BOM). Every `—` became `â€"`, in
  ~160 places in `product3dViewer.js` alone, plus a BOM at the top of each LWC — which is enough to
  break a deploy on its own.
  **Just use the Edit tool. `replace_all: true` does the same job with none of this.**
  Recovery, if it happens anyway: `sf project retrieve start` restores an Apex class cleanly, but
  it did **not** overwrite the LWC bundles. Those needed the mangling reversed in code — map each
  character back to its CP1252 byte and decode the result as UTF-8, which is exact and reversible
  because every original byte survives as one character. Strip the BOM separately; it is not part
  of the mangling. **Verify with Node reading real UTF-8, never with `Select-String`** — PS 5.1
  reads files as ANSI, so it reports mojibake for perfectly good UTF-8 and would have sent the
  diagnosis somewhere else entirely.
- **`three.min.js` does not contain `GLTFLoader` or `OrbitControls`.** They are separate
  files and are ES modules in modern releases. Bundle them into the static resource
  deliberately; don't discover this in week 4. **LWS is ON for LWC in `RCA_ORG`
  (`lockerServiceNext = true`)**, so this trap is live — verify the whole bundle loads before
  building anything on top of it. `lib/threejs-r128/` holds a UMD r128 build (`window.THREE`
  global, `loadScript`-compatible) that already loaded successfully in this org.
- **A STATIC RESOURCE URL MUST CARRY A VERSION, OR A REDEPLOYED MODEL NEVER REACHES THE SCREEN.**
  This cost most of a day on 2026-09-07 and produced two wrong diagnoses from me before the right
  one. `ProductConfigProvider.resolveAssetUrl` emitted `/resource/<name>` — a **stable** URL — and
  static resources are served with long-lived cache headers (`cacheControl = Public` is required for
  the guest showroom). A redeployed model therefore never reached the browser: **a hard refresh and
  a cleared cache did not shift it**, because the caching is not only the browser's.

  Symptom: the org is provably correct and the screen is provably stale. What that looks like —
  `StaticResource.BodyLength` matches the local file byte-for-byte, the metadata names the right
  resource, `getViewerConfigForProduct` returns the right `assetUrl`, and the old geometry is still
  on screen.

  Fixed by emitting **`/resource/<SystemModstamp epoch millis>/<name>`**, which is Salesforce's own
  documented form and exactly what `@salesforce/resourceUrl` produces for a statically imported
  resource. The number changes on every redeploy, so a new model gets a new URL and no cache can
  serve the old one. Queried **once per transaction** into a static map, and wrapped in try/catch
  because the guest showroom runs this too — un-versioned URLs still load, a broken showroom does
  not. `product3dViewer.assetUrlCandidates` needed **no change**: it concatenates the whole
  `/resource/...` path, so the extra segment survives the Experience-site rewrite.

  **Two diagnostic rules from how badly this went:**
  1. **Compare `StaticResource.BodyLength` to the local file size** — one query across the family,
     exact, and it separates "did not deploy" from "deployed and something else is wrong".
  2. When the bytes are provably right and the screen is provably wrong, **suspect the URL, not the
     user's browser.** "It must be cache" sounded complete, explained nothing, and sent the user off
     to clear a cache that was never the problem.

- **GLB size vs Static Resource limits.** Keep demo assets small (low-poly boxes, target
  <2MB each). If a real client asset exceeds the limit, the fallback is Content Asset or a
  CDN — which then needs CSP Trusted Sites configuration.
- **The Data Manager component is easy to break.** When editing the cloned flow, do not
  delete or unwire it. It maps config data between the UI and the context definition.
- **Custom signature capture is not qualified e-signature.** State this explicitly to
  prospects. Real e-sign means DocuSign/Adobe Sign behind the interface.
- **Missing contract files.** The metadata dictionary _was_ delivered — it is a tab in
  `docs/RCA-3D-Configurator-Backlog.xlsx`. `viewer-config.schema.json` is now written and
  implemented (Gate 4, 2026-08-18) — the contract between `ProductConfigProvider` and
  `product3dViewer`. Still genuinely missing: `api-contracts.md`, needed once Gate 5 wires
  `configuratorBridge` end to end.
- **Custom Metadata record XML needs three namespace declarations, not two.** `xmlns` and
  `xmlns:xsi` alone are enough for `CustomObject`/`CustomField` deploys, but a `CustomMetadata`
  _record's_ `<value xsi:type="xsd:string">`-style content additionally needs
  `xmlns:xsd="http://www.w3.org/2001/XMLSchema"` declared on the root `<CustomMetadata>`
  element — omit it and the deploy fails with an opaque `UNKNOWN_EXCEPTION` and no useful
  message, reproducing identically on retry (not transient, easy to mistake for an org glitch).
  Confirmed 2026-08-18 by diffing a manually UI-created record (which has all three namespaces)
  against a hand-written one that failed. The `fields="..."` attribute some older examples show
  on the root element is **not** required. Relevant again for S1.3's attach-mode records and
  any future guest/Virtual Showroom custom metadata.
- **`RCA_ORG`'s pre-provisioned "Configuration Rules" Rule Library Version is permanently
  broken and can't be activated.** `Configuration_Rules_v1` was provisioned with
  `ApiName = null`; `ApiName` is `createable` but never `updateable`, so it can never be
  activated (`CANNOT_INSERT_UPDATE_ACTIVATE_ENTITY: ... API name null provided is not valid`,
  reproduced identically via UI and direct API). **Don't try to fix that field or that record.**
  Fix confirmed 2026-08-18: don't hand-build a replacement via raw API insert either — a plain
  `sf data create record` on `RuleLibraryVersion` gets a real `ApiName` but comes up with zero
  `Sub Type Mapping` child rows (those aren't a queryable Data/Tooling API object; they're
  rendered by the Rule Designer's own Apex/UI layer, not something to hand-populate). Instead
  use the UI's own **Clone** action on the broken `Configuration_Rules_v1` record — Clone
  copies the Sub Type Mapping rows _and_ exposes/derives a working `ApiName`, unlike the plain
  "New" form. The org's live version is `Configuration_Rules_v3` (`RuleLibraryId
9Qshg0000002tMzCAI`) — `v2` (a hand-built attempt, missing mappings) was set `Inactive` and
  should stay that way. Only one version can be `Active` at a time (overlapping effective dates
  across two `Active` versions errors out) — retire the old one first if this ever needs
  redoing.
- **LIKELY NOT A BUG — reassessed 2026-08-22.** The pricing failure described below did **not**
  reproduce even once during the corrected stateful-flow testing: `add-nodes` +
  `update-nodes` + `delete-nodes` + `save-instance`, all with `executePricing: true`, returned
  `configuratorMessages: {}` every time and priced correctly. The difference is that those calls
  carried a well-formed `path`, a `qualificationContext` (`accountId`), and
  `returnProductCatalogData: false`. Strong indication the "pricing procedure bug" was another
  symptom of the malformed payload, not an org defect. **Do not spend time on the Pricing
  Procedure Builder theory below** without first re-reproducing it with a correct payload. Kept
  only as history.
- **The org's active pricing procedure has a real bug: adding a node via `configure` while the
  native configurator UI is also live on the same transaction fails pricing.** Error:
  `UNKNOWN_EXCEPTION: An error occurred while executing PricingSetting in Revenue Management
Default Pricing Procedure V1. nulltagName = LineItem`, attached to the transaction
  (`primaryRecordId`), not the new line. Confirmed via debug log that the callout itself is
  clean — this is entirely server-side. Ruled out (each via a clean isolated repro that
  succeeded): stale context, colliding node ids, a pre-existing rule violation elsewhere on the
  transaction, Client-Credentials vs interactive session type, `transactionLineId` scoping.
  Root cause per a matching Salesforce KB article for this exact error text: the pricing
  procedure's (`ExpressionSetDefinition` id `9QAhg0000003WmXGAU`) Context Definition mapping is
  likely misconfigured — its `PricingSetting` element's `LineItem` variable isn't mapped to the
  right context tag. Only diagnosable/fixable via the visual Expression Set / Pricing Procedure
  Builder in Setup (no field exposes this via SOQL) and fixing it is an **org-wide change**
  (affects every quote), deliberately not attempted — see
  `docs/spike-bridge-business-api.md` for the full ruled-out list before re-investigating.
  **Checked live at Gate 5 (2026-08-18) and this theory is now weaker, not stronger:** opened
  the Pricing Procedure Builder, found the `PricingSetting` element's `Line Item` input
  variable mapped to a context tag literally named `LineItem` (matching the error's
  `tagName = LineItem` exactly — so at first glance this looked like the confirmed bug), then
  used the builder's own **"Generate Context Tags"** auto-suggest action to sanity-check it —
  it returned **"There are no new tag value suggestions from the API,"** i.e. the platform
  itself considers the current mapping already correct. That rules out a simple static
  misconfiguration fixable by re-mapping a tag, and points back at the concurrency
  explanation instead (native panel + our bridge both live on the same transaction at once).
  Nothing was changed in the Pricing Procedure Builder. **Fix applied instead, in code**:
  `configuratorBridge`'s `buildLoadPayload`/`buildAddNodePayload`/`buildDeleteNodePayload` now
  set `executePricing: false` unconditionally (`configuratorBridge.js`'s `CONFIGURATOR_OPTIONS`
  constant) — sidesteps the buggy pricing execution entirely rather than fixing its root
  cause. `executeConfigurationRules` stays `true`; node mutations and rule checks are
  unaffected. The rep clicks **Update Prices** in the native panel to refresh pricing after a
  selection made through `product3dViewer`.
- **RESOLVED 2026-08-22 — the Business API 403 trap below is fixed, don't re-diagnose it.**
  `load-instance`, `get-instance`, `add-nodes`, `save-instance`, and the rest of that family
  used to return `403 FUNCTIONALITY_NOT_ENABLED: [IHeadlessConfiguratorFamily]` regardless of
  which Permission Sets/Permission Set Licenses were assigned. The actual fix: assign the
  **User Permission** "Product Configurator API User" (`HeadlessConfiguratorUser`) — a
  checkbox inside a Permission Set's own "User Permissions" tab, a different grant layer than
  Permission Sets/PSLs and easy to miss since it doesn't show up when querying
  `PermissionSetAssignment`/`PermissionSetLicenseAssign`. Confirmed via direct REST test on
  2026-08-22: all nine actions now return `201`. If this ever regresses, check that checkbox
  first before re-suspecting Edition/licensing.
- **`AttributePicklist(Value)` records default to `Draft` and stay that way until someone
  activates them.** Confirmed org-wide in `RCA_ORG` on 2026-08-18 — every single one is
  `Draft`, none `Active`. `Draft` values are selectable and preview fine in the configurator
  but **fail on Quote save** with _"Enter an Attribute Picklist Value that's in an active or
  draft state."_ Not yet fixed (deferred at user's request — worked around for Gate 1 by
  testing against Keyboard instead of Laptop Basic Bundle). **Any future demo/pilot product
  authored via metadata needs its attribute picklists explicitly activated**, or it'll hit
  this same wall the moment someone tries to save a configured line. Check each picklist
  record's own **Activate** action in the UI before assuming a bulk API `Status='Active'`
  update is equivalent — unconfirmed whether the button does anything beyond the field flip.
- **ROOT CAUSE OF THE "ENTITY IS DELETED" SAGA, FOUND 2026-08-22: `FRAME-TWR` WAS NEVER A
  BUNDLE.** Everything below about dual sessions, `contextMetadata`, `addedNodes` and removing
  `S01_OptionGroups` was chasing symptoms of this one modelling defect.

  Confirmed by SOQL: `FRAME-TWR` had **0 `ProductComponentGroup`** and **0
  `ProductRelatedComponent`** rows, and `Product2.Type` was **blank**. The working comparison,
  `Laptop Basic Bundle` (`LB001`), has `Type = 'Bundle'`, 2 component groups and 2 related
  components. The `configure` response confirmed it too — `"productComponentGroups": []`.

  So the rack was a **plain product pretending to be a configurable bundle**. Consequences, all
  of which we spent hours misdiagnosing:
  - the native configurator had nothing to configure (no option groups to render),
  - every option the viewer "added" became an **unrelated top-level quote line**, not a
    component of the frame — visible as flat sibling rows in Quote Line Items,
  - the Data Manager, opening a bundle with no components and then seeing loose lines appear and
    disappear underneath it, failed on save with _"entity is deleted"_.

  It also explains the API guide's `add-nodes` example adding **two** nodes — a `QuoteLineItem`
  _and_ a `QuoteLineRelationship` tying it to the parent bundle. We only ever added the first,
  because there was no bundle to relate to.

  **`Product2.Type` is `createable: true, updateable: false`** (only value: `Bundle`), so an
  existing non-bundle product can **never** be converted — not via Apex, not via REST
  (`INVALID_FIELD_FOR_INSERT_UPDATE`), not via the UI. The product must be **recreated**.

  Done 2026-08-22: old product retired as `FRAME-TWR-LEGACY` (`IsActive = false`, kept because
  quote lines reference it); new `FRAME-TWR` created with `Type = 'Bundle'`
  (`01thg000001vOxCAAU`) and rewired — PricebookEntry, ProductSellingModelOption,
  ProductCategoryProduct, ProductConfigFlowAssignment, all 6 Gate 5.5
  `ProductAttributeDefinition`s — plus the structure that was missing all along: component groups
  **Capacity / Compute / Power**, each with its `ProductRelatedComponent` (`M-CAP` / `M-CMP` /
  `M-PWR`).

  **`ProductRelatedComponent` gotchas hit while building it** (each a hard DML error):
  - `ParentSellingModelId` -> _"The parent selling model is unsupported for configurable product
    bundles"_. Omit it.
  - `ChildSellingModelId` -> same complaint for the component. Omit it too.
  - `MinQuantity = 0` -> _"Enter a positive number"_. Must be >= 1.

  **Remaining step, Setup-only:** the first `configure` against the new bundle returns
  _"We couldn't retrieve the product and price information. Ensure that the Product Discovery is
  set up correctly, or refresh the Decision Tables and try again."_ A newly created product is not
  in the pricing/discovery indexes until they are rebuilt — **Setup -> Decision Tables ->
  `Price_Book_Entry_Decision_Table_v2` -> Refresh** (limit 20 refreshes/hour; each takes minutes).
  There is a `POST /connect/pcm/index/deploy` endpoint for the product index, but its request
  schema is undocumented and every guessed field name was rejected, so use the UI.
  **Any future product added to this org needs this refresh before it will configure or price.**
  **Done 2026-08-22** — after the refresh, `configure` on the new bundle returns `success: true`,
  `errors: []` and all three `productComponentGroups` (Capacity/Compute/Power) with their
  components, prices and `productRelatedComponent` ids.

  Note both products are still literally named **`Rack Frame 42U`** — only `ProductCode`
  distinguishes them. The legacy one has been renamed `Rack Frame 42U (LEGACY - do not use)` and
  is `IsActive = false`, so only the bundle appears in Add Products. **An existing quote line
  created before 2026-08-22 still points at the legacy product** and will behave exactly as it
  did before — testing the bundle requires adding a _new_ line.

- **A bundle component needs TWO added nodes, not one — the second is what makes it a
  component.** Found 2026-08-22, immediately after the bundle rebuild above, and it is the other
  half of the same root cause. `add-nodes` must send the `QuoteLineItem` **and** an accompanying
  `QuoteLineRelationship`:

  ```jsonc
  "addedNodes": [
    { "path": [txnId, lineRef],
      "addedObject": { "id": lineRef, "SalesTransactionItemSource": lineRef,
        "SalesTransactionItemParent": txnId, "businessObjectType": "QuoteLineItem",
        "Product": "01t...", "PricebookEntry": "01u...", "ProductSellingModel": "0jP...",
        "UnitPrice": 899, "Quantity": 1 } },
    { "path": [txnId, lineRef, relRef],
      "addedObject": { "id": relRef,
        "MainItem": "0QL<parent bundle line>",      // must be a REAL persisted QuoteLineItem Id
        "AssociatedItem": lineRef,                   // the new line's ref
        "ProductRelatedComponent": "0dS...",
        "ProductRelationshipType": null,
        "AssociatedItemPricing": "NotIncludedInBundlePrice",
        "AssociatedQuantScaleMethod": "Proportional",
        "businessObjectType": "QuoteLineRelationship" } }
  ]
  ```

  This is in the official guide's own `add-nodes` sample; it was overlooked because before the
  rebuild there was no bundle to relate anything to. Confirmed live: with both nodes,
  `save-instance` produces a component whose `ParentQuoteLineItemId` is the bundle line, plus a
  `QuoteLineRelationship` row. **`delete-nodes` on the component line alone cascades the
  relationship away cleanly** — no need to delete it separately.

  **The response tree stays FLAT.** `configure` returns every line in
  `SalesTransaction[0].SalesTransactionItem[]` with `SalesTransactionItemParent` = the _quote_
  Id, components included — nesting is expressed only through `QuoteLineRelationship` /
  `ParentQuoteLineItemId` in the database. So `parseInstance()`/`extractLines()` needed no
  change; do not go looking for a nested `SalesTransactionItem` array, there isn't one.

  **Component ids come from the read, not from a separate query.** `configure`'s
  `catalogProducts[0].productComponentGroups[].components[]` carries, per component,
  `productCode`, `id` (Product2), `prices[0].pricebookEntryId`, `prices[0].unitPrice`,
  `productSellingModelOptions[0].productSellingModelId` and — the only source for it —
  `productRelatedComponent.id`. `configuratorBridge.extractCatalogComponents()` flattens that
  into the refs map, so `RcaBridge` no longer needs `ProductConfigProvider.getAddableProductRefs`
  for a bundle (it is kept as the fallback for a non-bundle product, where a top-level line is
  the correct result and the single-node payload is used). Sourcing them from the response keeps
  mutation driven by the same authoritative payload as rendering (invariant 5) and means only
  genuine components of _this_ bundle are addable.

  `MainItem` needs the parent's real `0QL` Id. `configuratorContext.transactionLineId` is that
  when reconfiguring a saved line, but a synthetic `ref_` when the product was just added
  (Gate 1) — `RcaBridge.parentLineId()` falls back to finding the line whose `Product` matches
  `catalogProducts[0].id`.

- **AN LWC FLOW SCREEN PROPERTY _CAN_ TAKE A COLLECTION — the type just needs `[]`.**
  Found 2026-08-22. `type="apex://ProductConfig.SalesTransactionItem[]"` deploys, binds to
  `S01_DataManager.salesTransactionItems`, and the flow activates (version 10, Active).

  **This corrects a wrong conclusion recorded twice in this file.** The earlier `addedNodes`
  dead-end concluded "an LWC screen component cannot declare a collection property (there is no
  `isCollection` in `js-meta.xml`)" — that is false. `isCollection` is a _custom property editor_
  concept; the `targetConfig` `type` attribute expresses a collection with `[]` (`Account[]`,
  `apex://MyClass[]`). Without the brackets the deploy fails with _"You can't assign the value
  of a flow variable to the input parameter … if the variable has the isCollection property set
  to true"_ — which reads like a platform limit but is really a type mismatch.

  Consequence: **the Data Manager's live line list is readable.** `salesTransactionItems` is the
  only view that includes changes made in the current session — `configure` reads the database,
  and the Data Manager holds everything until Save & Exit. It is therefore the sole source of a
  line id for a component added mid-session, which nothing else exposes (RCA does not publish
  the new id on the message channel).

  The `addedNodes` _write_ direction may also deserve a retry with `[]`, though it was rejected
  for a second reason too (a component output is not a "flow variable"); the read direction is
  confirmed working and is what the viewer now uses.

- **Select AND deselect from the 3D model both WORK — confirmed live 2026-08-22.** Clicking an
  empty slot selects; clicking a placed cube clears it; RCA's own checkboxes follow either way,
  and Save & Exit stays clean. Both are published on the configurator message channel — the
  viewer never writes to the database, so RCA remains the single owner of option state.

  The two messages are **not symmetric**, and that asymmetry is the whole difficulty:

  ```jsonc
  select:   { "field": "isSelected", "productRelatedComponentId": "0dS…", "value": true }
  deselect: { "field": "isSelected", "productRelatedComponentId": "0dS…", "value": false,
              "key": ["<bundleLineId>", "<componentLineId>"] }
  ```

  A select is derivable from the ProductRelatedComponent alone. **A deselect must name the line
  being removed, and a key that is missing _or stale_ hangs the native Data Manager on
  "Processing…" with every field disabled, recoverable only via Cancel.** Both were hit live.
  `product3dViewer.selectionChange()` therefore returns null rather than build a doubtful entry,
  and `publishStepChange()` publishes all-or-nothing — a half-applied switch would leave RCA and
  the model disagreeing.

  **`key[0]` — the bundle line — differs by launch path, and BOTH forms are accepted.**
  Configuring a saved quote line it is that line's real `0QL` Id, read from `configure`. From
  **Browse Catalog** the bundle line does not exist in the database at all, and RCA's own panel
  deselects with two session refs — captured live 2026-08-22:

  ```jsonc
  { "field": "isSelected", "value": false, "productRelatedComponentId": "0dS…", "key": ["ref_60613a3b_bf61_4dcd_af80_6826f5b1235c", "ref_830e3231_2d9e_46e2_b2ac_f6e8b8db466d"] }
  ```

  So a `ref_` is acceptable there. **Take it from `configuratorContext.transactionLineId`** —
  the flow already hands us the ref for the line being configured (Gate 1: a `ref_` when adding,
  a `0QL` when reconfiguring), so no matching is involved. `product3dViewer.sessionRootRef()`.

  **Do NOT find that line by searching for it.** Searching the session list for a top-level line
  of the configured product hung the Data Manager live: a quote that already holds a saved rack
  has such a line, so the search named a real line _other than the one being configured_. The
  same mistake in the read direction — resolving `rootProductId` from metadata so
  `findRootLineId` has something to match when the catalog is absent — made a brand-new catalog
  configuration open showing that other line's components. One wrong id, two different bugs, and
  both were avoidable by using the id the platform handed us instead of looking for it.

  **Where the component line id comes from** — two sources, in order:
  1. the `configure` read, for a component that was already saved when the screen opened;
  2. `S01_DataManager.salesTransactionItems`, the Data Manager's live line list, for one added
     during this session. That is the _only_ place such an id exists: RCA mints it and never
     publishes it, `configure` cannot see it (the Data Manager holds every change until Save &
     Exit), and supplying our own `ref_` on select does **not** make RCA adopt it (tested,
     rejected — see the hang list below).

  **The live line list's fields are PascalCase** — the same DTO the `configure` response uses:
  `Product`, `ProductCode`, `LineItemPath`, `Deleted`, `SalesTransactionItemParent`, with a
  **lowercase `id`**. A camelCase guess (`item.product`) silently matched nothing and cost a
  round. Match on `Product` (a not-yet-saved line can carry no `ProductCode`), skip rows flagged
  `Deleted` (removed lines linger in the session), and scope by `LineItemPath` so another
  bundle's component on the same quote is never picked.

  It is used **only as an id lookup**, never as a render source. An earlier attempt made it the
  render source; a list it could not map produced zero lines and blanked the scene, making a
  just-clicked cube flash and vanish. As a lookup, a miss simply means "id unknown" and nothing
  moves.

  Also seen while this was wired up: RCA warned _"The number of child products selected in the
  product component group … isn't in the specified range … range 0-1"_ for all three groups.
  **Confirmed resolved** — gone on a freshly opened Configure session, so it was session debris
  left by the failed publishes, not a bundle modelling fault. Worth remembering as a symptom: a
  rejected/half-applied publish can leave the Data Manager's session holding duplicate
  components, and the warning describes that session, not the saved quote.

- **Do NOT invent message-channel payloads — three live hangs came from exactly that.** Every
  time the symptom was identical and severe: the native footer stuck on "Processing…", every
  field disabled, a null-dereference `Script error` from `aura_prod.js`, recoverable only via
  Cancel.
  1. A deselect published without `key` — RCA's own deselect carries
     `key: [bundleLineId, componentLineId]`, a select carries no key at all. The asymmetry is
     real; do not reason from symmetry.
  2. A select published _with_ a caller-supplied `ref_` key, on the theory that RCA would adopt
     it the way `add-nodes` adopts a supplied id. **It does not** — RCA mints its own id and the
     following deselect addressed a line that never existed.
  3. A deselect whose `key[0]` was _searched for_ rather than taken from the flow — see the
     `key[0]` note above. The shape was right and the id was real; it just named a different
     line. **A well-formed key pointing at the wrong record hangs it exactly like a malformed
     one**, so "the payload looks correct" is not evidence.

  Capture the real message from RCA's own panel and mirror it exactly. **The component
  subscribes to the channel it publishes on**, so its own messages echo straight back and are
  otherwise indistinguishable from RCA's — a capture meant to reveal what RCA sends can quietly
  be a recording of what we sent. Label them if you ever capture again.

- **A component that changes RCA state has no useful failure signal — build one before
  debugging it.** Three separate rounds were lost guessing at a click that "did nothing",
  because a click that threw looked exactly like a click that was correctly inert. The actual
  cause each time was mundane and local, not a platform behaviour:
  - `publishStepChange` referenced `this.publishedSignatures` after that field had been deleted
    with the diagnostics it belonged to. Spreading `undefined` throws, inside a DOM event
    handler with no `try/catch` — which surfaces only as `Script error. null`.
  - `addEdgeOutline` threw inside `renderScene()`, which both callers invoke without `await`;
    the rebuild stopped before placing any option geometry, leaving nothing to click.

  Both are now structurally prevented: `handlePointerUp` and `renderScene` each catch and
  surface via `errorMessage`, so a failure looks like a failure. When stripping code, sweep for
  orphaned `this.*` references — a field can be deleted while its usage survives, and neither
  ESLint nor Jest catches it.

- **`useMockBridge = true` disconnects the viewer completely — and looks like it is working.**
  On the mock path `cycleStep` never calls RCA _and_ `connectedCallback` skips the channel
  subscription, so clicks change local state only and RCA's messages are never received. It
  presents as "select and deselect both work, but nothing reaches the configurator".
  **Diagnostic shortcut: if deselecting a component you just added works, you are on MockBridge**
  — that case is impossible against a real org. Check the flow's `useMockBridge` input first.

- **THE PUSH CHANNEL EXISTS AFTER ALL — `lightning__productConfigurator_notification`.
  Found 2026-08-22. This invalidates a load-bearing assumption held since Gate 2.**

  Every prior conclusion that "no Lightning Message Channel exists, so direct API calls it is"
  rested on `sf org list metadata -m LightningMessageChannel` returning nothing. **That command
  only lists CUSTOM message channels.** Platform channels in the `lightning__` namespace never
  appear in it, so the check could not have found this one no matter what.

  Verified in `RCA_ORG` by deploy probe, with a negative control so the result means something:

  | Import                                                                   | Deploy                                                                        |
  | ------------------------------------------------------------------------ | ----------------------------------------------------------------------------- |
  | `@salesforce/messageChannel/lightning__productConfigurator_notification` | **succeeds**                                                                  |
  | `@salesforce/messageChannel/lightning__thisChannelDoesNotExist`          | fails — _"Unable to retrieve metadata for system message channel descriptor"_ |

  Salesforce validates these imports at deploy time, so a successful deploy is proof the channel
  is real. Source: a vendor's public description of this same integration — _"receives
  configuration state from Data Manager inputs and publishes attribute, quantity, and component
  changes as **valueChanged** messages through the required
  `lightning__productConfigurator_notification` LMS channel."_

  **Why this matters more than anything else in this file:** it is the missing two-way channel.
  The dual-session problem — our bridge committing through the headless API while the native Data
  Manager holds a stale cached session, producing _"entity is deleted"_ on Save & Exit — exists
  precisely because we had no way to tell the Data Manager what we changed. Publishing
  `valueChanged` on this channel is that way, and is how the prior-art demo keeps native panels
  and a custom LWC in agreement.

  **Message payload — captured live 2026-08-22** from the native Attributes Panel (it is not in
  the public docs; the Help article
  `ind.product_configurator_third_party_configurator_ui_component_lightning_message_service.htm`
  is JS-rendered and does not extract):

  ```jsonc
  {
    "action": "valueChanged",
    "data": [
      {
        "key": ["0QLhg000000CtGrGAK"], // the quote line the change applies to
        "field": "AttributeField",
        "attributeId": "0tjhg0000004LPKAA2", // an AttributeDefinition Id
        "value": "2026-08-25"
      }
    ]
  } // always a STRING, incl. "true" / "50"
  ```

  `attributeId` is an **AttributeDefinition Id**, which is why the viewer config keys its
  attribute map by that Id.

  **A picklist attribute's `value` is the `AttributePicklistValue` Id (`0v6…`), not the label.**
  Confirmed live — this is the single most likely thing to silently break attribute styling,
  because metadata authors naturally write "Jet Black" and the lookup then misses with no error.
  `ProductConfigProvider` registers each style under **both** the authored text and the resolved
  picklist value Id.

  Other captured fields, once `S01_OptionGroups` was restored:

  ```jsonc
  { "field": "isSelected", "productRelatedComponentId": "0dS…", "value": "true" }
  { "key": ["0QL…", "ref_…"], "field": "ProductSellingModel", "value": { "psmId": "0jP…" } }
  ```

  `isSelected` is how an option add/remove in RCA's own panel is announced — the viewer applies
  it directly rather than re-reading, because the change lives in the Data Manager's session and
  is not in the database until Save & Exit.

- **ARCHITECTURE 2026-08-22 — the viewer is the 3D surface ONLY; RCA's native panels own every
  selection.** This is the user's explicit direction and matches the prior-art demo on a
  re-reading: their custom LWC renders the model, and attribute/option selection happens in
  RCA's own panels.

  What changed:
  - `S01_OptionGroups` **restored** to the cloned flow (it had been removed while chasing the
    dual-session theory). Recovered exactly, not hand-written: obsolete flow **version 7** still
    contained it, so its 15 input bindings were read via the Tooling API
    (`SELECT Metadata FROM Flow WHERE Id = …`, then re-serialized into the screen XML). The
    managed template flow is _not_ retrievable, so this is the only way to get that block back.
  - `product3dViewer`'s panel contains **only the 3D canvas, errors and rule violations** — no
    option list, no attribute pickers, no diagnostics. Anything that duplicates an RCA panel
    recreates the two-owner problem, and raw debug text reads as unfinished in front of a
    prospect.
  - The viewer **subscribes** to the configurator channel to re-render, and **publishes** to it
    to change a selection. It never writes to the database.

  **"Entity is deleted" is resolved** — confirmed live: one owner of option state, not two.

  Visual: white scene background with black edge outlines (`SCENE_BACKGROUND`,
  `EDGE_LINE_COLOR`), so the viewer sits on the page rather than punching a dark hole in it. The
  previous near-black background also made a "Jet Black" chassis invisible, which reads as an
  attribute change having done nothing.

- **The response lists the WHOLE quote flat — scope every render to the configured line.**
  Confirmed live 2026-08-22, after three separate UI bugs that all traced back to this one
  omission. `transactionContext.SalesTransaction[0].SalesTransactionItem[]` contains every line
  on the quote, and **all of them carry `SalesTransactionItemParent` = the Quote Id**, including
  bundle components. That field is therefore useless for scoping. Parentage is carried by:

  - **`LineItemPath`** — `"<parentLineId>/<lineId>"` for a component, just `"<lineId>"` for a
    top-level line. This is the cheap, reliable discriminator.
  - **`SalesTrxnItemRelationship[]`** — `{ MainItem, RootItem, RootItemProductCode,
ProductRelatedComponent, AssociatedItemRole: "BundleComponent" }`, present on components.

  Rendering `extractLines()` unfiltered caused: a second rack's components appearing inside the
  rack being configured; a brand-new configuration opening pre-selected from an existing line;
  and stale cube counts that "fixed themselves" when the other quote line was deleted.
  `extractComponentLines(response, rootLineId)` is now the only thing the viewer renders from.
  When the bundle line is not persisted yet (`transactionLineId` is a `ref_`), the correct
  answer is **nothing selected** — never fall back to matching by product, or a new
  configuration inherits another line's state.

- **`getComponentOptionCodes` exists because the catalog is unavailable on the catalog path.**
  RCA's Option Groups panel announces a selection by **ProductRelatedComponent Id**. That maps
  to a product code via `configure`'s catalog — but only once the bundle line is persisted.
  Configuring straight from Browse Catalog (the gear icon next to Add) hands the flow a
  synthetic `ref_`, so there is no catalog, and every selection message was silently dropped
  while attribute messages kept working — a confusing asymmetry worth recognising quickly.
  `ProductConfigProvider.getComponentOptionCodes(frameOptionCode)` reads
  `ProductRelatedComponent` off the product structure instead, so it works on both paths. It
  takes the frame's `Option_Code__c` from metadata, so invariant 3 holds.

- **Saved attribute values must be read back, and must NOT clobber in-session changes.**
  The configured line carries `SalesTransactionItemAttribute[]`, each entry
  `{ AttributeKey (AttributeDefinition Id), AttributeValue (text), AttributePicklistValue
(0v6 Id, null for non-picklist), AttributeDefinitionCode }` — confirmed live:
  `CHASSIS_COLOR value="Arctic White" picklistValue=0v6hg00000052KYAAY`. Without reading these,
  reopening a saved configuration renders in default colours while RCA's panel correctly shows
  the saved values.

  **But a session's own attribute changes are not committed until Save & Exit**, so a read that
  happens in between (selecting a component triggers one) reports the _old_ value. The viewer
  therefore keeps `persistedAttributeValues` (from reads) and `channelAttributeValues` (from the
  message channel) separately and merges with the channel winning. Replacing one with the other
  in either direction loses a real user change.

- **Attribute-driven rendering is metadata-authored (Gate 5.5, partial).** Three new
  `Configurator_Asset__mdt` fields — `Attribute_Code__c`, `Attribute_Value__c`, `Color_Hex__c` —
  let a record say "when CHASSIS_COLOR is Graphite, render #3A3A3C". Records store the portable
  **`AttributeDefinition.Code`** (e.g. `CHASSIS_COLOR`), never the org-specific `0tj` Id;
  `ProductConfigProvider.buildAttributes()` resolves Code -> Id at runtime and emits
  `attributes[attributeId].valueStyles[value]`, so the same metadata deploys to any org
  (invariant 3). An unresolvable Code is skipped, not fatal. `Model_Asset_URL__c` /
  `Variant_Name__c` are read into the same style map, so a future attribute value can swap the
  model or a GLB material variant rather than just a colour, with no code change.

  Authored so far: `CHASSIS_COLOR` -> Graphite `#3A3A3C`, Arctic White `#E8E9EB`, Jet Black
  `#141416`. **CustomMetadata `<label>` is capped at 40 characters** — a longer one fails the
  deploy with _"Value too long for field: MasterLabel maximum length is:40"_.

- **SUPERSEDED by the LMS finding above — ARCHITECTURE CORRECTION 2026-08-22 — inside the flow,
  do NOT mutate via the headless API. Feed the native Data Manager instead.** This supersedes the
  dual-session analysis below. Its own conclusion ("all routes to the Data Manager are closed
  except `addedNodes`, which is unbindable") was reached without knowing the LMS channel existed.

  The prior-art demo video (see "Prior art reference") was re-examined against a screenshot and
  transcript. It shows the native panels **kept** (the right-hand column is RCA's own Attributes
  Panel + Option Groups — "UNCATEGORIZED" is RCA's literal label for uncategorised attributes,
  which our own `configure` response also returns), with the custom LWC only on the left. And it
  works: _"options are selected on the left and on the right at the same time"_, _"all these
  changes are saved to our quote lines"_, _"we can again save and exit"_.

  So a channel exists. The earlier conclusion that "all four routes are closed" checked only one
  _kind_ of route — ways to **join** the Data Manager's session (LMS, `configuratorContext.
contextId`, `contextMetadata`) or to **notify** it (`RefreshEvent`). It never checked the
  opposite direction: **handing work to it as input.**

  `S01_DataManager` has an **`addedNodes` input** — type resolved live as
  `List<ProductConfig.SalesTransactionItem>`, whose fields are exactly what our `add-nodes`
  payload already builds:
  `product, productCode, pricebookEntry, productSellingModel, quantity, unitPrice, id,
salesTransactionItemSource, businessObjectType, groupId, startDate, endDate, …`
  It also exposes a **`salesTransactionItems` output** — the live line list from its own session.

  Together those are the two-way channel:
  - **Read**: bind `S01_DataManager.salesTransactionItems` into the viewer -> render from the
    native session's live state (invariant 5 satisfied by RCA's own data, no DB read).
  - **Write**: expose a flow output and bind `S01_DataManager.addedNodes` to it -> the Data
    Manager performs the add **in its own session**, so the native panel updates, configuration
    rules run, and Save & Exit commits coherently.

  `product3dViewer` implements this as **native mode** (`nativeSalesTransactionItems` +
  `pendingAddedNodes` properties). When `nativeSalesTransactionItems` is bound the viewer makes
  **no database writes at all** and never calls `RcaBridge.applySelection`. Unbound, the previous
  standalone behaviour is retained.

  **LWC metadata gotcha:** an Apex-typed flow property uses **dot** notation for a managed
  namespace — `type="apex://ProductConfig.SalesTransactionItem"`. The double-underscore form the
  Flow XML itself uses for variables (`ProductConfig__ConfiguratorContext`) is rejected at deploy
  with _"Type … is either not supported by 'lightning__FlowScreen' or does not exist."_

  **DEAD END — confirmed 2026-08-22, do not re-attempt the `addedNodes` write path.** The
  `pendingAddedNodes` output deploys fine and the binding is even accepted as flow _metadata_,
  but the flow version comes back `InvalidDraft`, and forcing activation gives the real reason:

  ```
  The input parameter "Added Nodes" can accept multiple values, so the assigned value
  must be a flow variable with the isCollection property set to true.
  ```

  `addedNodes` requires a **collection**, and an LWC screen component cannot declare a collection
  property (there is no `isCollection` in `js-meta.xml`) — nor is a component output a "flow
  variable" in the sense that message requires. That is exactly why Flow Builder's picker showed
  _"No results"_ when binding Added Nodes to `x3DProductConfiguratorViewer.*`: nothing our
  component can expose is bindable there. **No custom LWC can feed `addedNodes`.**

  **Consequence for reading the prior-art demo:** since that channel is closed for everyone, the
  video cannot be using it either. The earlier reading of its screenshot ("they kept the native
  panels") was over-confident — `UNCATEGORIZED` is _not_ proof of a native panel, because RCA's
  own `configure` response returns that exact label, so a custom panel rendering
  `catalogProducts[].attributeCategories[]` produces it too. The native chrome that _is_ clearly
  visible (Product Validation / Instant Pricing / Compact Mode toggles, the pricing banner) all
  belongs to `S01_ConfigHeader`, which would be kept either way. Best current reading: **their
  right-hand panel is their own component and they removed `S01_OptionGroups` /
  `S01_AttributesPanel`** — i.e. the standard Third-Party Configurator pattern. Their Save & Exit
  works partly because the demo only ever _adds_; adds work in our build too, only deletes
  conflict.

  The read direction (`S01_DataManager.salesTransactionItems` -> `nativeSalesTransactionItems`)
  was **not** rejected and remains available if a use for it appears.

  **THE DOCUMENTED PATTERN — found 2026-08-22, and our headless-API architecture already matches
  it. The only mistake was ADDING our component instead of REPLACING one.** Confirmed by two
  independent write-ups of the Third-Party Configurator pattern
  ([Folder IT](https://folderit.net/how-to-build-a-custom-product-configurator-in-salesforce-lwc-business-apis/),
  [StratusCarta](https://www.stratuscarta.com/post/revenue-lifecycle-management-part-4-product-configurator)):

  > In your cloned flow, open the main screen element (S01_ProductConfiguratorUI). **Remove the
  > default "Product Configurator Option Groups" (S01_OptionGroups) component.** Drag your custom
  > LWC component into the screen.
  - **Keep**: Data Manager, Header, Attributes Panel, Transaction Header, Summary, Footer.
  - **Remove**: `S01_OptionGroups` **only**.
  - The custom LWC uses the **headless Business APIs exclusively** for every mutation —
    `load-instance` / `add-nodes` / `delete-nodes` / `set-product-quantity` / `save-instance` —
    **not** the Data Manager. That is exactly what `RcaBridge` already does.

  So the "Entity deleted" conflict was never an API problem: it was two option selectors on one
  screen, the native one feeding the Data Manager's cache while ours wrote through the API.
  Removing `S01_OptionGroups` leaves a single owner of option state.

  Verified safe to remove: nothing in the flow references `S01_OptionGroups.*` (its outputs are
  consumed by nothing). A version with it removed deploys as a valid `Draft`, so the edit is
  structurally sound.

  **Still open after this change:** the same sources say the custom component calls
  `save-instance` itself while "the Data Manager handles the final transaction-level save". Our
  bridge saves per mutation; the pattern implies one session held open and saved once. If
  anything still misbehaves around Save & Exit, that is the next thing to reconcile — not the
  API layer.

  **The headless Business API work is not wasted** — reads, attribute writes, Virtual Showroom and the
  MCP layer all still need it. What was wrong was using it for _mutations inside the flow_.

- **SUPERSEDED — "Entity deleted" modal on deselect + Save & Exit (dual-session analysis).**
  Correct as a description of standalone mode, but the conclusion "no channel exists" was wrong;
  see the correction directly above. Reported 2026-08-18, still reproducing
  2026-08-22 after the bridge was migrated to the real `delete-nodes` + `save-instance` flow.

  **Why the migration did not help (diagnosis corrected 2026-08-22):** the original write-up
  blamed "our Apex DML deleting behind the Data Manager's back", which implied that deleting via
  RCA's own API would fix it. That was wrong. `S01_DataManager` loads the transaction into its
  own in-memory session when the screen opens and holds it until Save & Exit. Our bridge opens a
  _separate_ session and commits to the database. The record is gone from under the Data
  Manager's cached copy either way — via DML or via `delete-nodes` — so Save & Exit still
  references a row that no longer exists. **The problem is that there are two independent
  sessions on one transaction, not which API performs the delete.**

  **The fix is to join the native session, which needs a Flow Builder change.** Confirmed from
  the flow definition: `S01_DataManager` exposes a `contextMetadata` output (the native
  `S01_OptionGroups` component consumes it), and there is still no Lightning Message Channel in
  the org, so a flow binding is the only available channel. `product3dViewer` now takes a
  **`Data Manager Context Metadata`** property — bind it to `S01_DataManager.contextMetadata`.
  When it yields a session id, `RcaBridge` switches to **shared mode**:
  - mutations use the native `contextId` instead of opening one via `load-instance`,
  - `save-instance` is **never** called — the native Save & Exit performs the commit,
  - `getState()` reads via `get-instance` on that session rather than `configure`, because the
    changes are uncommitted and a database read would not see them.

  Unbound, behaviour is exactly as before (own session, immediate commit). The viewer renders a
  one-line diagnostic saying which mode it is in, and when metadata is supplied but yields no id
  it prints the key/value preview — that is the fact needed to decide the next step, and it can
  only be learned by running inside the real flow.

  **Timing trap, hit and fixed 2026-08-22 — read the Data Manager's outputs LAZILY.** The first
  build resolved the shared context once inside `initialize()` (first `renderedCallback`) and the
  viewer reported "Data Manager context not bound" even though the binding was verifiably present
  in the active flow XML. Cause: `S01_DataManager` populates its flow outputs _asynchronously
  after_ the screen first renders — the same timing that makes `configuratorContext.contextId`
  null at render time (Gate 1). Snapshotting the value at init therefore captures a null and
  silently locks the bridge into own-session mode for the life of the screen. `RcaBridge` now
  takes a `getSharedContextId` **function** and re-reads it per call, and the viewer's diagnostic
  is a **getter** so it reflects the value currently supplied rather than one captured at init.
  Any future flow-supplied Data Manager output must be treated the same way — assume it is absent
  on first render.

  **If `contextMetadata` turns out not to carry a session id**, the remaining options are
  (a) replace the native `S01_OptionGroups` component with our own UI so only one thing drives
  the Data Manager (the actual Salesforce "Third-Party Configurator" pattern — our component was
  added _alongside_ it, which is what creates the dual session), (b) soft-delete by setting
  `Quantity = 0` so the cached record still exists, or (c) accept it and keep deselect out of
  the demo narrative.

- **A property can't be removed from an LWC's `targetConfig` while ANY flow version still
  references it — including obsolete ones.** Removing `nativeContextId` from
  `product3dViewer.js-meta.xml` failed the deploy with _"The targetConfig is missing a property
  that's referenced in these flow versions: '3D Configurator - Product Config Clone-5'"_, even
  though the **active** flow version no longer binds it (confirmed by retrieving the flow — only
  the active version comes back, which is why this is easy to misdiagnose). Kept as a
  deprecated, unused `@api` property plus its `targetConfig` entry. To actually remove it, delete
  the obsolete flow versions first.
- **Hotspot pills do not scale past a handful of components — there is a Hide Hotspots toggle.**
  Added 2026-09-05 with the ACSE cart, whose 21 options put 21 dots over a model barely wider than
  they were; the user could not see the product they were configuring. The dot-plus-hover-label
  design was already the mitigation (a pill per option had been worse), and it is not enough at
  this count. `hotspotsVisible` hides the whole `.hotspot-layer`, not the individual entries,
  because the Arrange panel's coordinate rows are built from `hotspotEntries` and dropping them
  would empty that panel. `rebuildHotspots` re-asserts the choice after every rebuild, or adding a
  component would silently bring hidden pills back. Nothing becomes unreachable while they are
  off — the checkbox panel and RCA's own option groups still select every component.
  **If a product ever needs pills filtered rather than hidden wholesale, filter by component
  group** — that is the axis the user already thinks in, and it is what `Step_Key__c` gives for
  free. Do not filter to "selected only": that removes the only way to add a component from the
  model, which is the feature's whole point.
- **CSS in an LWC's stylesheet may not reach DOM the component creates in JS.** Under synthetic
  shadow DOM the compiler rewrites every selector to also match a per-component scope attribute
  that it stamps onto elements _from the template_ — an element built with
  `document.createElement` has no such attribute, so the rule can silently fail to match and the
  element renders unstyled. Hit while adding hotspot pills (2026-08-23): the failure mode is
  invisible in Jest and would have shown up only as a pile of plain buttons in the corner of a
  live demo. Pill appearance is therefore applied **inline** in `product3dViewer.js`
  (`HOTSPOT_BASE_STYLE`), with class names kept for tests and future native-shadow styling. The
  pre-existing `.viewer-container canvas` rule has the same exposure and may never have applied;
  it only sets `cursor`/`display`, so nobody noticed. **Style manual DOM inline, or verify the
  rule actually lands.**

- **A hierarchy Custom Setting's `getInstance().Id` is NULL even when the record exists — never
  use it as an existence test.** Found 2026-08-24 building the `Configurator_Admin__c` /
  `Enable_Placement_Mode__c` switch that gates the viewer's Arrange (placement-authoring) controls.
  The returned record is synthesised by merging the hierarchy, not the stored row, so `Id` is null
  while `Enable_Placement_Mode__c` reads back correctly. The code used `Id == null` to mean "nobody
  has configured this setting, fall back to the flow input" — so an explicitly **unticked** checkbox
  was indistinguishable from an unconfigured org, fell through to the flow input (which was `true`),
  and unticking the checkbox appeared to do nothing at all, surviving hard refreshes and cache
  clears. Use a direct `[SELECT Id FROM Setting__c LIMIT 1]` when "configured vs. not" must be
  distinguished from "false".
  Two related mistakes were in the same build, both worth avoiding: `@AuraEnabled(cacheable=true)`
  on a settings read means a stale answer survives a refresh (this one is called **imperatively**,
  not `@wire`d, so an admin's change takes effect on the next screen); and a getter that falls back
  to a permissive default _while the answer is still outstanding_ flashes an admin control up for a
  rep — `placementSettingLoaded` separates "not asked yet" from "no record", and hidden is the
  default until known.
- **A near-horizontal camera makes a horizontal drag plane useless — the plane must face the
  camera.** Found 2026-08-24 from the single most frustrating bug in the placement tool: dragging a
  part in Front or Side view made it "pop out and fly off somewhere". `beginPlacementDrag` built
  the drag plane as a fixed horizontal `THREE.Plane((0,1,0), -y)`, but the Front/Side presets put
  the camera only ~3° above horizontal, so the pointer ray runs almost _parallel_ to that plane:
  a few pixels of pointer travel throw the intersection point hundreds of units away, and once the
  ray tips past parallel it lands on the opposite side entirely. Top view was the only usable one
  because it alone meets the plane square-on. Fixed by choosing the plane from the camera:
  looking down (`|viewDir.y| > PLAN_VIEW_MIN_TILT`) keeps the horizontal plane and the
  surface-snap height, and a shallow view uses a camera-facing plane where all three axes come off
  the plane point — so Front drags left/right and up/down, Side drags forward/back and up/down,
  with no modifier key. `leashToBounds()` clamps to the base model's bounding box plus `DRAG_LEASH`
  as a backstop, so no future arithmetic slip can send a part somewhere it has to be hunted for.
  **General rule: any pointer-ray-onto-plane interaction needs the plane oriented to the camera,
  or it is degenerate from some viewing angle.**
- **PLACEMENT IS NOW SURFACE-DROP, NOT THREE-VIEW COORDINATE SETTING — 2026-08-24.** The plane fix
  above made dragging _work_, but the user's real objection was the exercise itself: _"one thing i
  need to set from top, one from front, one from side, still it didn't align properly, so it's very
  painful."_ Two concrete bugs came from the same root — height was derived independently of the
  thing being pointed at. A plant dragged from the desk onto the mobile drawers **fell to the
  floor** (`frameSurfaces()` deliberately excluded every add-on, so the downward ray found nothing
  and "nothing underneath" meant "drop to the floor"), and parts **sank into the model** when placed
  from Top, because nothing tied the height to a surface.
  Replaced by `surfaceDropPoint()`: **one ray from the camera through the cursor, against real
  geometry**, giving all three coordinates at once. The part's `baseCentre` is placed at the hit
  point, so it rests ON what is being pointed at — point at the desk and it sits on the desk, at the
  drawers and it sits on the drawers, past both and it sits on the floor. Works from **any** camera
  angle, so Top/Front/Side became a convenience rather than a required three-pass ritual, and a part
  can no longer intersect the geometry it was placed against.
  Details that matter: `dropTargets()` includes **every** mesh under `contentGroup` (base product
  _and_ other add-ons — stacking a part on a part is normal) while excluding the dragged part and
  its descendants, since attach-mode parts are children of the frame and a self-hit makes a part
  climb its own height every frame. Upward-facing hits are preferred (`SURFACE_UP_MIN`) so pointing
  at the desk's front edge means "on the desk", not "clinging to its side panel"; the nearest hit is
  the fallback. `surfaceHeightAt()` and `frameSurfaces()` were **deleted** — leaving them would have
  left two competing placement models in one file. The camera-facing plane survives only as the
  fallback for pointing at empty space, and `leashToBounds()` still backstops everything.
- **TRIED AND REVERTED 2026-08-24 — a one-click "Align" that snapped every part to the centre of
  whatever surface it was resting on.** Grouped parts by supporting mesh (re-using the same
  "what's beneath this point" raycast the drag itself uses) and centred each group across that
  mesh's footprint, snapping rotation to 15° in the same pass. Live result did not match intent —
  it visibly rearranged a deliberate placement (monitor/lamp/keyboard/plant on the desk, drawers
  separate) rather than making a small correction, because grouping by "current supporting mesh"
  regrouped things the user had NOT asked to be regrouped whenever the desk is one mesh with
  several parts on it — a keyboard's centre-of-the-whole-desk-top target is nowhere near where it
  was dragged. Reverted in full (button, `handleAlignAll`/`supportMeshFor`/`centerGroupOnSurface`,
  `ROTATION_SNAP_DEGREES`/`SUPPORT_PROBE_LIFT`). **If centring/snapping is revisited, it needs to
  correct EACH part relative to its OWN current position** (nudge toward the nearest natural
  alignment — centred on the surface's other axis, or aligned with a neighbouring part) rather
  than recomputing a fresh grid layout that ignores where the user actually put things.
- **Placement panel rows now name their own metadata record, 2026-08-24.** The user's stated
  confusion — "which metadata record do I save this into" — was solved directly instead: each row
  in the Coordinates panel has a (?) with a native-title hover naming the exact
  `Configurator_Asset__mdt` `DeveloperName` and the two fields to paste into — **`Position__c` and
  `Rotation__c`** as of 2026-09-05 (they were `Attach_Offset__c` / `Attach_Rotation__c` when this
  was written). `ProductConfigProvider` now selects `DeveloperName` and emits it as
  `metadataRecordName` on both the frame and every option (`docs/viewer-config.schema.json`
  updated to match — `additionalProperties: false` on both objects means a new key needs a schema
  entry or the config fails its own validation). Threaded option -> hotspot entry -> placement row;
  a native `title` attribute rather than a custom popover, so it needs no extra component state and
  works the same for mouse, keyboard focus, and a screen reader.
- **FIXED same day — the help icon named the wrong record for an attribute-overridden part.** The
  user caught it directly: does the metadata record change for a different chair model, and if
  so why did the help icon show the same record regardless? It should have changed and didn't —
  a real bug, not a labelling nitpick. When an attribute value (e.g. `WS_CHAIR_STYLE = Stool`)
  swaps in a different model, `placeAt` sources that part's position from the ACTIVE STYLE
  RECORD's own position fields (now `Position__c`/`Rotation__c`, via `attributeOffsetFor`), not the base
  option's — a genuinely different `Configurator_Asset__mdt` row. The help text had no path to
  that record at all; it always read `option.metadataRecordName`, the base option, regardless of
  which style was in force. Fixed by giving attribute-value style entries their own
  `metadataRecordName` too (`buildAttributes` in `ProductConfigProvider.cls`, reusing the
  `DeveloperName` already selected for the base query) and adding
  `product3dViewer.metadataRecordFor()`, which mirrors `attributeOffsetFor`'s exact precedence —
  same target list (`optionCode` then `stepKey`), same "first style with an `attachOffset` wins"
  — so the help text can never name a record other than the one that actually decided the part's
  position. When an override is active the text now says so explicitly ("active attribute
  override") rather than looking like the everyday default.
- **THE CAMERA NOW FRAMES ONCE AND NEVER AGAIN — 2026-09-05. This REVERSES the two entries
  below; do not restore automatic re-framing.** User-reported against the 21-part ACSE cart:
  _"whenever i click on the dots the model got zoomed out every time and it's not easy to locate
  what changes."_ Both entries below were honest fixes to real complaints (a camera that only
  zoomed out; a camera that snapped), but they were tuning _how_ it re-framed while the real
  problem was _that_ it re-framed. Every selection and every attribute change moved the camera,
  so the one thing the user was looking for — what just changed — moved at the moment it
  appeared. The more components a product has, the worse it gets, which is why the 3-option rack
  and 6-option workstation never surfaced it.
  `rebuildScene` now calls `fitCameraToModel` **only when `!this.cameraFramed`**. The easing
  (`cameraGoal`/`stepCameraGoal`) is kept and still runs for the camera presets, which are the
  deliberate way back: every Top/Front/Side/3D button calls `fitCameraToModel(true)` itself.
  **The first fit must still pass `tighten: true`** — with `tighten` false, a model that already
  fits at the default distance takes `fitCameraToModel`'s "already on screen" early return and
  never sets the orbit target or `cameraFramed`, so it is never framed at all. Caught while
  making this change, not in review.
  Accepted cost: adding a large component can leave it partly out of frame until the user presses
  a preset. That is strictly better than the camera moving under them on every click.
- **THE FIT IS TIGHTER WHEN THE MODEL IS STILL — 2026-09-14.** `fitCameraToModel` always sized
  for the circle the model sweeps when auto-rotating, which on a boxy product is up to a third
  wider than the model itself; since auto-rotate now starts OFF, that margin was wasted on every
  open. It now fits the box's 8 corners when `autoRotate` is off and the swept ring when it is on,
  and switching Rotate ON runs a non-tighten fit so the camera pulls back only if the turn would
  clip. `CAMERA_FIT_EDGE` (0.96) keeps a sliver so an outline hotspot is not cut. **The user
  re-confirmed, explicitly, that the camera must NOT move on add/remove** - not even a soft
  re-centre of the orbit target was wanted ("sirf mai zoom in/out karu tabhi view badle"). So a tall
  part added after the first frame extends out of view until a preset is pressed, and that is the
  chosen behaviour; the presets are the way to re-fit. Do not add automatic re-centring.
- **Camera only zoomed OUT, never back in, after the first render — 2026-08-24.** User-reported:
  "zoomed out when I add a product component, also on initial load." `fitCameraToModel` always
  had a `tighten` mode that lets the camera move closer, but `rebuildScene` only ever passed it
  on the very FIRST call (`!this.cameraFramed`) — every rebuild after that only pulled the camera
  BACK when something no longer fit, and never re-tightened, so a component that once needed a
  wider view left the camera at that distance forever, even after that component was removed or
  swapped for something smaller. Fixed by always passing `tighten: true` in `rebuildScene`. The
  viewing ANGLE the user has orbited to is preserved regardless (see `direction` inside
  `fitCameraToModel`) — only the distance is re-optimised on every rebuild, so this re-zooms but
  never re-spins the camera.
- **Re-framing SNAPS and sits too far back — both fixed 2026-09-04, and they were two separate
  causes that felt like one complaint** ("model gets zoomed out whenever I add a component or
  change an attribute, make it smooth").
  1. **Too far back** was geometry, not margin. The fit sizes for the CYLINDER the model sweeps,
     since auto-rotate is on by default and a pose-tight fit clips a quarter-turn later — correct
     intent, wrong shape: it sampled the four corners of the SQUARE containing that circle, which
     is 1.41x wider than the model can ever be. Now samples `CAMERA_FIT_RING_SAMPLES` points on
     the circle itself, cutting roughly 29% off the distance for a width-constrained model like
     the desk while staying just as rotation-safe.
  2. **Snapping** was the camera arriving in one frame. `fitCameraToModel` now sets a
     `cameraGoal` and `stepCameraGoal()` eases toward it in the render loop (`CAMERA_EASE` per
     frame, ~1/3 second). **It eases only the DISTANCE along the current view direction and the
     orbit TARGET, never the angle** — that is what lets it coexist with OrbitControls, whose
     `update()` re-derives its spherical from the live camera position every frame, so
     auto-rotate keeps owning the azimuth and a user drag is never fought mid-gesture. Clip
     planes are set to span both ends of the move, since the camera is now in transit for several
     frames. The FIRST fit still snaps: there is no previous view to ease from and easing from a
     default would look like the model flying in.
     Not visually verified — a WebGL canvas cannot be checked from here; confirmed only as a clean
     deploy. Guest showroom needs an Experience site republish to pick it up.
- **Coordinates panel's Copy button copied a STALE value, not what was just typed — 2026-08-24.**
  User-reported: "type a new coordinate, click Copy, it shows the previously saved one, I lost
  all progress." The 3D object was never actually reverted — the CLIPBOARD content was simply
  wrong. `handleCopyRow` read `event.currentTarget.dataset.value`, bound to `row.offset` in
  `placementList` — a snapshot taken whenever `refreshPlacementList()` last ran (panel open, a
  drag). `handlePlacementInput` updates the live 3D object on every keystroke but DELIBERATELY
  never calls `refreshPlacementList()` (doing so would rebuild every input's value from the
  object's rounded position on every keystroke, fighting the user's own typing and moving the
  cursor mid-edit) — so the snapshot silently went stale the moment someone typed. Same
  mechanism explains the second complaint, "individual copy doesn't show Copied like Copy all
  does": `row.copyLabel` is baked into `placementList` at refresh time, not a live getter (unlike
  `copyAllLabel`, which IS a getter reading `copiedKey` directly) — so nothing ever re-evaluated
  it after a click.
  Fixed: `handleCopyRow` now recomputes the row fresh from the live object
  (`describePlacement(entry)`) instead of trusting the stale attribute, then calls
  `refreshPlacementList()` after copying (which also makes its own "Copied" label appear).
  `handleCopyAll` refreshes first too, for the same reason. A new `onblur` handler on both the
  offset and rotation inputs (`handlePlacementBlur`) re-syncs the whole panel once a field is
  actually done being edited, without touching it on every keystroke. **General rule: never let
  a copy/export action read a UI snapshot that a live-editing input can silently outdate — read
  the source of truth (the object itself) at the moment of the action.**
- **`ContentDocumentLink` REJECTS a `QuoteLineItem` Id — a quote line cannot hold a file.** Found
  2026-09-04 building Gate 6. The insert fails with `FIELD_INTEGRITY_EXCEPTION, Linked Entity ID:
id value of incorrect type: 0QLhg…: [LinkedEntityId]`. Same storage-type family that stops
  `QuoteLineItemAttribute` taking ordinary DML — these RCA objects are not backed by normal record
  storage, and Files is one more thing that assumption breaks. **Fix: link the file to the parent
  `Quote` and put the quote line Id in the FILENAME** (`Configuration-<lineId>.png`). Each line on a
  quote still owns a distinct document, `Configuration_Snapshot_Id__c` still identifies it exactly,
  and superseding still works per line. Worth checking before assuming any other RCA object accepts
  attachments, notes, or feed items.
  Confirmed the same day that **plain `update` on `QuoteLineItem` DOES compile** (unlike
  `QuoteLineItemAttribute`, which needs `Database.insertImmediate`/`deleteImmediate`), so the
  storage-type limits are per-object — test the specific object rather than generalising either way.
  Also: **`QuoteLineItem` has no `ProductCode` field** in this org, only `Product2Id` — a product
  code costs a join to `Product2`.
- **A metadata-API field deploy grants NO field-level security — not even to a System
  Administrator.** Found 2026-09-04: all three Gate 6 fields deployed `Created` successfully, and
  `ConfigurationSnapshotService` compiled against them, yet anonymous Apex as `aadhar@ipt.com`
  failed with _"No such column 'Configured_SKU__c' on entity 'QuoteLineItem'"_ — which reads like
  the field does not exist rather than like a permission problem, and is the single most misleading
  part of this. Fields created through the Setup UI get FLS from the wizard's profile step; fields
  deployed as metadata get none. Fixed with the `Configurator_User` permission set (the one the
  Metadata Dictionary already called for), which now carries the three field permissions plus Apex
  class access. **Any future custom field this project deploys must be added to it in the same
  change**, or it will be invisible with a confusing error.
- **`WebGLRenderer` needs `preserveDrawingBuffer: true` or `toDataURL()` returns a BLANK image.**
  Not an error — a silently empty PNG, which in a demo means a snapshot that looks saved and is
  white. The renderer had been created without it since Gate 3, harmless until something actually
  read the buffer. `captureSnapshot()` additionally calls `render()` immediately before reading,
  since with auto-rotate running the last composited frame is already a frame or two stale.
- **The Top/Front/Side/3D camera presets are NOT gated on Arrange mode — that gating was removed
  deliberately 2026-09-04.** They were originally placement-authoring tools, but they are what a
  rep reaches for immediately before Save Snapshot, and a customer in the read-only showroom now
  gets them too (previously that header held only Rotate). The header's remaining mode toggles —
  Rotate and Arrange — moved behind a **gear menu** to stop the row overflowing; `Coordinates`
  still appears inline while Arrange is active. The menu closes on item selection (each handler
  sets `toolsMenuOpen = false`) and on click-outside or Escape, via one persistent
  `document` listener pair (`dismissToolsMenu`) registered in `connectedCallback` and removed in
  `disconnectedCallback`. **The gear's own handler must keep its `stopPropagation()`** — without it
  the opening click bubbles straight to the document listener and the menu shuts again instantly,
  which presents as the gear doing nothing at all.
- **The drawing is captured MANUALLY, from a Save Snapshot button — this is a deliberate decision
  and it reverses an earlier one. Do not "restore" auto-capture.** Auto-capture was built
  2026-09-04 (debounced 4s after each `applyState`) because the prior-art transcript says the
  reference does it that way. The user reversed it the same day, correctly: **the snapshot exists
  for the quote document, so the image lands on customer-facing paperwork, and the rep should
  choose both the moment and the camera angle.** Auto-capture took whatever angle the model
  happened to be at — with auto-rotate running that is effectively arbitrary, and it produced a
  live PDF with the desk low-left and the monitor clipped.
  Consequence worth keeping straight: **`captureSnapshot()` is deliberately WYSIWYG** and performs
  no re-framing. A forced 3/4 view was added while capture was automatic (where the alternative was
  a random angle) and removed with it — re-imposing a "better" angle would take away the control
  the button exists to give.
  The trade-off accepted: if nobody presses the button, the quote PDF has no drawing. That is
  visible and fixable by the rep, unlike a silently wrong picture.
- **A CLASSIC QUOTE TEMPLATE IS NOT IN THE METADATA API — it is UI-only, and no agent can read or
  edit one.** _(Still true of the CLASSIC template, but it is no longer a constraint on the
  project: the **Document Builder** template that replaced it IS a `FlexiPage` and therefore fully
  retrievable, editable as XML, and packageable. See the Document Builder section under Gate 7. The
  "packaging consequence" paragraph below applies only if the classic template is still in use.)_
  Confirmed 2026-09-04 by listing all 287 metadata types in `RCA_ORG`: there is no
  `QuoteTemplate` type, and the engine (`quoteTemplateDataViewer.apexp`) is managed. So the
  template cannot be retrieved, diffed, version-controlled, or deployed to another org, and every
  remaining Gate 7 item (logo, section layout, column trimming, and finding where the
  "Quote Acceptance Information" block comes from — it is emitted by the template engine, not by
  the page layout) **has to be done by a human in Setup -> Quote Templates.** Do not offer to
  inspect or change it, and do not infer its contents from the Quote page layout: the two are
  independent, which is exactly what made that acceptance block look like it came from nowhere.
  **Packaging consequence:** the drawing field, the Apex and the permission set all travel with the
  package; the template does not. A new org needs the template rebuilt by hand, which is why those
  steps live in `docs/3D-Configurator-Handbook.docx` Part 3.
- **DELETING A CUSTOM FIELD SILENTLY DROPS IT FROM EVERY PAGE LAYOUT AND QUOTE TEMPLATE.** Hit
  2026-09-04 renaming `Configuration_Drawing__c` -> `Saved_Configuration__c`. A metadata deploy
  cannot rename a field in place — a changed `fullName` creates a _second_ field — so a rename is
  always create-new + repoint-references + delete-old, and the delete takes the layout and template
  references with it with no warning and no error. Re-adding them is manual. **Budget that before
  renaming any field a document or layout depends on**, and do the create + all repoints in a
  single deploy (a failed deploy rolls back every component in it, including ones reported `OK`).
- **`Configuration_Payload__c` IS A POINT-IN-TIME RECORD AND IS ROUTINELY STALE. Never read it to
  show the CURRENT configuration.** Found 2026-09-04 from a user report: Save Snapshot, then Save &
  Exit, then generate a link — and the showroom showed the _previous_ configuration. Cause:
  `saveConfiguration` derives SKU and payload by reading the **database**, but RCA's Data Manager
  holds a session's changes until Save & Exit, so a Save Snapshot pressed mid-session necessarily
  captures the PRE-EDIT state. (The PNG it captures is the one thing that IS current, since that
  comes off the live canvas.) Proven live: the stored field held 2 attributes while the quote
  actually had 6.
  Fix: `ConfigurationSnapshotService.currentPayload(quoteLineId)` derives from the database on
  demand, and `ShowroomController` calls it instead of reading the field. **Anything customer- or
  document-facing that must reflect what is actually saved has to derive, not read the field.**
  The stored field remains correct as a historical record for the order/document path.
  Two related fixes in the same change: `ConfigurationSnapshotService` became `inherited sharing`
  (it would otherwise have hit the exact guest-sharing trap `ProductConfigProvider` already hit),
  and `ShowroomController` now identifies the configured line **structurally** — a top-level line
  other lines hang off — rather than by `Configuration_Payload__c` being populated, which had made
  the whole showroom depend on someone having pressed Save Snapshot first.
- **A FAILED DEPLOY ROLLS BACK EVERY COMPONENT IN IT — including ones the output reports as
  `OK`.** Hit 2026-09-04: `ShowroomLinkGenerator` showed `OK` in a deploy that then failed on a
  quick action, so its new `@AuraEnabled` method was rolled back; the next deploy failed with
  _"Unable to find Apex action method"_, which reads like the method was never written. **If the
  overall `STATUS: Failed`, treat NOTHING in that deploy as deployed**, whatever the per-component
  lines say. Re-deploy the whole set together once each piece is valid.
- **`Auth.SessionManagement.getCurrentSession()` IS FATAL FOR A GUEST USER, AND try/catch DOES NOT
  SAVE YOU.** Found 2026-09-04 when the first real customer pressed Accept & Sign and got a generic
  "We couldn't record your acceptance". The platform kills the whole request with _"Guest users must
  never have a session ID created as it would be a security problem"_ — visible only as the `Status`
  on the guest's `ApexLog`, never as a caught exception. It was called (wrapped in try/catch, which
  was never reached) to capture the signer's IP, and it passed every test because those ran as an
  **admin, who has a session**. There is no alternative from an LWC guest context —
  `ApexPages.currentPage()` is null outside Visualforce — and an IP sent up from the browser is
  forgeable and worthless as evidence, so `Signer_IP__c` is simply left null.
  **Two general lessons: never call a session/identity API in guest-reachable code, and a guest-path
  feature is NOT tested until it has been exercised as the guest** — admin-context Apex has a
  session, a real e-mail sender, and file-creation rights that the site guest user does not.
  Diagnosing this needs a `TraceFlag` on the guest user (`005hg00000366AfAAI` here) plus
  `sf apex log get`; the `ApexLog.Status` column carries the message even when the operation row
  next to it reads Success.
- **A guest CAN create a `ContentVersion` but CANNOT create the `ContentDocumentLink` that attaches
  it to a Quote.** This is the precise line, established 2026-09-04 only after the first real
  signature: the file was genuinely created (41KB, correct PNG) and ended up linked to a **User Id**
  — Salesforce's automatic owner link — and to nothing else, so it was invisible on the Quote while
  `Database.insert(link, false)` swallowed the failure. **Two swallowed failures in a row hid this**;
  that flag is a decision to discard evidence, so log the errors whenever it is used.
  Fix: the guest transaction no longer attempts a file at all (it would only orphan one). The PNG is
  stored on `Showroom_Token__c.Signature_Image__c`, and `ShowroomLinkGenerator.fileSignature` →
  `ShowroomSignatureService.fileSignatureOnQuote` attaches it from the **rep's** context, called
  automatically and idempotently whenever the quick action opens. Verified: filed at 41,085 bytes,
  and calling twice still yields one file.
  Note `ContentDocumentLink` **must be filtered by a single `LinkedEntityId`** in SOQL — anything
  else fails with _"Implementation restriction: ContentDocumentLink requires a filter by a single Id
  on ContentDocumentId or LinkedEntityId"_.
- **SIGNED STATE BELONGS TO THE QUOTE, NOT THE LINK.** Found by the user asking what happens if they
  generate a second link after acceptance. Signed-ness was read off the token, so a fresh link on an
  already-accepted quote showed an inviting blank signature pad, and signing it would have
  overwritten the first signature's record. `applySignedState()` now looks for any signed token on
  the same quote, and `submitSignature` refuses on that basis. Verified: a new link on an accepted
  quote reports `alreadySigned` with the original signer and date, and re-signing is refused.
- **A guest user CAN create a `ContentVersion` — I guessed otherwise and was wrong.** While chasing
  the failure above I predicted the `insert ContentVersion` was the culprit and wrote it up as a
  trap before the evidence was in. The first successful live signing then produced
  `Signature-<quoteId>.png` at 41 KB, created **by the guest user**. Corrected here rather than left
  standing, because a false trap costs more than no trap. The real and only cause was the session
  call above. **This is the failure mode the "get one real signal" rule exists for: I had the guest
  `ApexLog` available and reasoned from a hunch first.**
  What was kept from that round, on its own merits: the signature PNG is stored on
  `Showroom_Token__c.Signature_Image__c` as the durable copy, and the Quote attachment is
  best-effort inside a try/catch. Filing an attachment is not the record of acceptance, and an
  uncaught throw there would take the whole signing down _after_ the token was already stamped
  `Signed` — half-recorded, with the customer told to try again.
- **Never ship a UI control for a security feature that is not implemented.** The Generate
  Showroom Link action briefly offered a "Require a one-time passcode" checkbox because the token
  field and DTO flag existed — but the passcode GATE (S6.5) did not, so ticking it produced a
  link that _claimed_ to be protected and was open to anyone with the URL. A control that silently
  does nothing is worse than an absent one. **Reinstated 2026-09-04 in the same change that built
  the gate**, which is the rule: the control and the enforcement ship together or neither ships.
- **Don't delete a throwaway spike component from the org before its replacement is wired
  into the flow that references it.** `configuratorBridgeSpike` is still embedded in
  `X3D_Configurator_Product_Config_Clone`'s `S01_ProductConfiguratorUI` screen as of Gate 5 —
  deleting the LWC from the org first would leave that screen referencing a component that no
  longer exists and likely break the flow. The correct order: in Flow Builder, add
  `product3dViewer` to the screen and remove `configuratorBridgeSpike` from it _in the same
  edit_, save, confirm the flow still opens — only then delete `configuratorBridgeSpike` from
  the repo and the org. Same ordering applies to any future throwaway-spike retirement.

---

## Demo hygiene

This asset is shown live to prospects. Therefore:

- A clean demo state is a fresh quote with the Medical Cart added, not a script; the seed
  scripts in `data/demo/` are idempotent and can be re-run if product data is ever damaged.
- The viewer must degrade gracefully: if a GLB fails to load, show labelled placeholder
  geometry, never a blank canvas or a stack trace.
- Never demo on live internet dependencies. Static resource only.
- Keep a `MockBridge` demo path that works with no org connectivity, as an on-stage fallback.
- Seed data uses neutral names (`Rack Frame 42U`, `Compute Node 2U`) — nothing that hints
  at another prospect.
- **Republish the Experience site after ANY LWC change**, or the showroom keeps serving the
  `main.js` built at the last Publish (see the LWR trap under Gate 8). A viewer improvement
  demoed internally is not in the customer-facing showroom until then.
- **Press Save Snapshot before demoing the quote PDF.** Capture is manual by design, so a quote
  nobody snapshotted prints with no drawing — which is the whole point of the Gate 7 demo.
- **WARM THE ORG BEFORE DEMOING — open and close one Configure session. A product-metadata change
  makes the NEXT configure cost ~12 seconds.** Measured 2026-09-06 after a live demo was spoiled by
  a "1 minute to load" first configure: **11,687 ms cold vs 1,179 / 1,348 ms warm** on the same
  quote, minutes apart, with no code change between them. RCA rebuilds its caches on the first
  configure after product metadata moves, and every setup script in `data/demo/` invalidates them.
  This is not the 2-3s per-interaction lag documented in Known Traps — that one is per attribute
  change and permanent; this is once, and avoidable.
  **Practical rule: never deploy product metadata on the day of a demo**, and if you must, click
  through one full Configure session afterwards so the audience gets the warm number. The cost of
  forgetting is the whole first impression, since the cold hit lands on the opening screen.
- **`Showroom_Token__c` debris was cleared 2026-09-04 — all 15 deleted, the object is now empty.**
  Every generated link is a live, working URL into a real quote, so they accumulate as genuine
  exposure rather than harmless test rows. Clear them again after any link-generation testing
  (`delete [SELECT Id FROM Showroom_Token__c];`). Note `sf data delete bulk` rejects a CSV written
  by PowerShell's `Set-Content -Encoding utf8` — the BOM makes it fail with _"The 'delete' batch
  must contain only ids"_; use anonymous Apex or `-Encoding ascii`.
- Still to clear before a prospect demo: a legacy `Rack Frame 42U (LEGACY - do not use)` product
  (inactive, but quote lines created before 2026-08-22 still point at it and will not behave like
  the bundle).

---

## Commands

`RCA_ORG` is the default target org (`.sf/config.json`), so `-o` is optional.

```bash
sf project deploy start -o RCA_ORG
sf apex run test -o RCA_ORG --code-coverage --result-format human
sf org open -o RCA_ORG
npm run test:unit          # Jest
npm run lint
```

`RCA_ORG` is a Developer Edition org with RCA enabled — not a scratch org, and there is no
source tracking. Deploys are one-way; the org is the only place the RCA managed metadata
exists, so scratch orgs are not a substitute for it. `RCA_ORG` is also registered as a Dev
Hub if scratch orgs are ever needed for isolated LWC/Jest work.

---

## Stop and ask before

- Adding any product-specific branching to Apex or JS
- Adding a second caller of an RCA API outside `configuratorBridge`
- Widening guest-user object or field access
- Choosing a namespace or making packaging decisions (affects AgentExchange path)
- Changing the demo product away from the rack
