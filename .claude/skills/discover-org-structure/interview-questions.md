# Org-structure interview questions

The nine interview items `discover-org-structure` asks, one at a time, via `AskUserQuestion`, in
this order. Comments in `org-structure.yaml` that say "item N" or "Phase 1 item N" refer to these
numbers.

The shape: **identity first, then the full org structure (BUs, LOBs, shared departments,
sensitivity notes), then infrastructure scope (cloud/regions/tiers), with environments last in one
consolidated pass.** Asking "which tiers does this BU need" while still discovering the BU list
forces revisiting units already moved past; asking it once, after every BU/department is known, is
simpler for both sides and is what item 9 is for. Structure is gathered before cloud/region/tier
scope so the org's actual shape is settled before any infrastructure-flavored question comes up.

1. **Organization identity.** A short name/slug for the organization being modeled (used only as
   a label in the YAML, never as a literal Databricks resource name — that happens in
   `map-org-pattern`). It also becomes `<org-slug>`, the org's own subfolder. If the user is
   working from a real company's public org chart as a *reference/example* for shape rather than
   modeling that company directly, say so in the `name` field explicitly (e.g.
   `"acme-financial (shape inspired by a public reference, not modeling a real company)"`) rather
   than silently adopting the real name — this project's `databricks` repo is public. Ask which it
   is if unclear.
2. **The list of business units (BUs)** — just names/slugs at this point, not their environment
   tiers yet (that's item 9). A short slug per BU (lowercase, will become a naming-convention
   `domain` segment in `map-org-pattern` — same character rules as `docs/naming-conventions.md`'s
   catalog `domain`: starts with a letter, lowercase alphanumeric).
3. **For each BU in that list, one at a time**: its display name, and whether it splits into lines
   of business (and if so, their slugs/names — not every BU needs LOB-level granularity; a small
   BU can skip straight to schemas in `map-org-pattern`). Work through the whole BU list before
   moving to the next item — still no environment-tier question here, that's item 9.
4. **Shared/functional departments** that cut across BUs rather than belonging to one (e.g. a
   platform engineering, compliance/audit, or finance team that needs read/write across multiple
   BUs' data). Ask for the list first, then go through each one (display name, which BUs it needs
   access across) the same one-at-a-time way as item 3 — again, no environment-tier question yet.
   Record these separately from BUs — they get modeled as cross-cutting groups in
   `map-org-pattern`, not as another BU.
5. **Any stated data-sensitivity or isolation requirements** per BU/LOB/department (e.g. "this
   unit's data must never be queryable by that unit," "this dataset has PII"). Record these
   verbatim as flags on the relevant node — `map-org-pattern` will note where the project can
   enforce them today (catalog/schema-level grants) versus where it can't yet (row/column-level
   ABAC masking is reserved vocabulary in naming-conventions.md, not an implemented mechanism —
   say so rather than promising it).
6. **Cloud + regions in scope.** This project's platform skills are AWS-only today
   (`create-workspace`'s module is AWS-specific) — if the user describes a multi-cloud org, note
   that only the AWS portion is buildable via this project's current skills, the rest is
   documentation-only. If more than one region is in scope, don't stop here — which tier(s) use
   which region is item 8, right after environment tiers are known.
7. **Environment tiers actually in use, org-wide.** Confirm the org uses some subset of
   `dev`/`stg`/`prod` (per naming-conventions.md) — don't assume all three; some orgs skip `stg`
   entirely, some sandbox environments don't map to any of the three cleanly (ask how to classify
   those rather than inventing a fourth tier).
8. **Environment → region mapping** (only ask if item 6 named more than one region; skip this item
   entirely for a single-region org — every tier obviously uses that one region). For each
   environment tier from item 7, which region it deploys to. This is real, load-bearing data —
   every workspace `map-org-pattern` maps onto later needs one concrete `aws_region`, and there is
   no default to fall back on if this is never asked. A specific BU/department needing a
   *different* region than this org-wide mapping is a per-unit override, captured in item 9
   alongside its environment tiers, not invented here.
   - If the user mentions a **DR/failover region** for any tier (a second region alongside the
     primary), don't assume what that means — ask specifically whether it needs a full duplicate
     (its own catalogs too, region-qualified naming — a real scope expansion this pipeline doesn't
     build today, since Unity Catalog metastores are region-bound: a workspace in a different
     region can't share the primary region's catalogs) or a **workspace-only standby** (no
     catalogs created here, ever — data replication to that region is a separate concern outside
     the organization skills). The workspace-only shape needs no new mechanism — `01-pattern`
     already supports a workspace with `catalogs = {}`. Record which tiers get a DR standby and
     which region, e.g. as `dr: { region: <region>, tiers: [<tier>, ...] }` — omit entirely if no
     DR requirement was stated.
9. **Now, the consolidated environments pass**: with every BU and shared department already known
   from items 2–4, go through the full list — one at a time, same as before — and confirm which
   environment tiers *each one specifically* needs (a small internal-tools BU might only ever need
   `dev` — don't assume the org-wide set from item 7 applies uniformly). If item 8 established more
   than one region is in play, this is also where a unit's *region override* would come up (rare —
   only if the user states one; don't ask "does this unit need a different region" as a matter of
   course, that's inventing a question item 8 didn't already justify).

Don't invent BUs, LOBs, or departments the user didn't mention.
