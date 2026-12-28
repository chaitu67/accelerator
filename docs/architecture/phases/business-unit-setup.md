# business-unit-setup skills

Skills in this group add **one new business unit (or shared department) to an org that already
exists** — its `org-structure.yaml`/`databricks-mapping.md` already committed, its pattern already
chosen (from `organization-setup`). Where `organization-setup`'s `discover-org-structure`–`deploy-organization` discover and roll out an *entire*
org from nothing, this group is the narrower, incremental sibling for the far more common
day-two case: "the org is already modeled and mapped, now add one more unit to it."

Runs after `organization-setup` (not nested inside it) because it assumes `organization-setup`'s output already exists —
this group never discovers an org from scratch and never decides which pattern applies; it reuses
whatever `map-org-pattern` already decided for this org.

## Scope: workspace only, not catalogs — and only the unit's first tier

This group creates the new unit's **workspace** and nothing else. Lines of business (catalogs)
for the new unit — even its one flat, no-LOB-split catalog, if it doesn't split — are deliberately
out of scope here; that's `line-of-business-setup`'s job, run once the new workspace is actually `RUNNING`.
This mirrors `deploy-organization`'s own "two-phase reality" (a brand-new unit's workspace and
its catalogs can't land in the same PR/apply, since the catalog's provider needs the workspace's
real, Databricks-assigned URL) — just applied to one incrementally-added unit instead of a whole
org's rollout.

`deploy-business-unit` also only ever deploys the unit's **first (lowest) environment tier**.
Under `01-pattern` (and any pattern with dedicated per-unit workspaces), each (business unit ×
environment tier) is its own separate Terraform unit — its own `unit_key` (`<bu_key>_<env>`), own
workspace, own scaffolded file (confirmed against `docs/examples/organization/01-pattern/meridian-financial/databricks-mapping.md`'s
`retail-dev`/`retail-stg`/`retail-prod`, three distinct workspaces for one BU). A unit that needs
more than one tier gets its later tiers from `environment-tier-setup`, one at a time, `dev` before
`stg` before `prod` — never a second run of `deploy-business-unit` for the same unit.

## Pipeline

```
discover-business-unit  -> org-structure.yaml + databricks-mapping.md updated with the new
                                unit (its full set of requested tiers; no lines_of_business yet)
deploy-business-unit    -> add-pattern<NN>-unit.sh scaffold + pattern<NN>_units.auto.tfvars
                                entry for the unit's FIRST tier only (unit_key <bu_key>_<env>,
                                host null, catalogs {}), submitted via open-terraform-pr
                                        |
                                        +--> line-of-business-setup, once this tier's workspace is RUNNING
                                        |
                                        +--> environment-tier-setup, for this unit's next tier
```

## Skills in this phase

- `discover-business-unit` — interviews the user, one `AskUserQuestion` pop-up at a time, for
  a single new business unit or shared department: slug, display name, environment tiers, region
  override, sensitivity notes, and (for a shared department) which existing BUs it needs access
  across. Requires the target org's `org-structure.yaml`/`databricks-mapping.md` to already exist.
  Writes the new unit into both files, following `discover-org-structure`/`map-org-pattern`'s own schemas exactly. Never asks
  about lines of business.
- `deploy-business-unit` — takes the unit `discover-business-unit` just added and actually creates its **first**
  tier's workspace: runs that org's pattern's `add-pattern<NN>-unit.sh <bu_key>_<env>` scaffold,
  adds the workspace-only `pattern<NN>_units.auto.tfvars` entry (`host = null`, `catalogs = {}`),
  and submits via `open-terraform-pr`. Never bundles catalogs into this PR, never deploys a
  second tier for the same unit (that's `environment-tier-setup`), never applies Terraform locally.

## Before running anything in this phase

Confirm `org-structure.yaml` and `databricks-mapping.md` already exist for the target org (from
`discover-org-structure`/`map-org-pattern`) and that its pattern is already decided.
If either is missing, this group doesn't apply yet — point at `organization-setup` instead of
improvising a pattern choice here.

## Convention

- A new skill follows [`docs/skill-standard.md`](../../skill-standard.md): its own folder
  `.claude/skills/<name>/` (flat, no numbers) with `metadata.layer: organization`. Its
  place in this phase is set by `metadata.requires`, and it shows up in `registry/skills.yaml`.
- Keep examples generic (abstract or already-established placeholder domains), never a real
  company's name or org chart — same rule as `organization-setup`, since `databricks` is public.

## Constraints (apply to the whole phase)

- Never discovers or maps a whole org from scratch — that's `organization-setup`'s job; this
  group only ever adds one unit to an org that already has both files.
- Never decides or changes which pattern an org uses — inherited as-is from that org's existing
  `databricks-mapping.md`/`pattern-definition.md`. If the existing pattern genuinely doesn't fit
  the new unit's needs, stop and say so rather than forcing it — that's a `map-org-pattern` conversation.
- Never creates a line-of-business catalog for the new unit, even a flat, no-LOB-split one — that
  always goes through `line-of-business-setup`, once the workspace is `RUNNING`.
- Never deploys more than one environment tier for a unit in a single `deploy-business-unit` run — a unit needing
  `stg`/`prod` beyond its first tier gets those from `environment-tier-setup` instead.
- Never applies Terraform locally, in any skill in this group — `deploy-business-unit` submits via
  `open-terraform-pr` only.
