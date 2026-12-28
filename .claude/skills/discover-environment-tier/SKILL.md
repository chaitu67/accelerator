---
name: discover-environment-tier
description: Confirms the next environment tier for an existing business unit or shared department, verifies lower tiers are actually deployed first, and records the tier's planned workspace in the org's structure and mapping docs. Use when the user wants to promote an existing unit to a new tier, such as giving a dev-only unit a stg or prod workspace. Not for a brand-new unit (use discover-business-unit).
metadata:
  layer: organization
  kind: workflow
  risk: writes-docs
  requires: [map-org-pattern]
---

# Discover environment tier

## Goal

Confirm one new environment tier for a unit that already exists and already has a lower tier
deployed, verify `dev` before `stg` before `prod` against real state, and record the tier in
`org-structure.yaml` and `databricks-mapping.md` (infra repo) for
`deploy-environment-tier`. It never creates the unit, never decides pattern or catalog shape (inherited
from the org's `databricks-mapping.md`/`pattern-definition.md`), never asks about lines of business,
and never touches Terraform.

## When to use

### Use when

- The user wants to promote an existing business unit or shared department to a new environment
  tier (e.g. give a dev-only unit a `stg` or `prod` workspace too), one tier at a time.

### Do not use when

- The unit does not exist at all yet — use `discover-business-unit` then `deploy-business-unit`.
- The tier is confirmed and needs its workspace — use `deploy-environment-tier`.
- The tier's workspace is `RUNNING` and needs catalogs — use `discover-line-of-business` then
  `deploy-line-of-business`.

## Inputs

### From the user

- **Target unit** — which existing unit to promote; no default.
- **Target tier** — the next tier; default: the lowest requested tier not yet deployed.
- **Scope confirmation** — needed only if the tier is not in the unit's `environments` list yet.
- **Region** — only for a multi-region org whose tier needs a non-default region; default: the org's
  `environment_regions[<tier>]`.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — the unit's `environments`, `region_overrides`, `organization.regions`, `environment_regions`, `dr` block.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — the unit's row.
- `docs/organization/<NN>-pattern/pattern-definition.md` — the unit's shape rules.
- `<infra-repo>/infrastructure/` — which `pattern<NN>_units_<unit_key>.tf` files (`<bu_key>_<env>`) exist.

### From upstream skills

- `discover-org-structure` / `map-org-pattern` or `discover-business-unit` — the unit's entry and row.
- `deploy-business-unit` (or `deploy-organization`) — at least one lower tier already deployed.

## Prerequisites

- [ ] `org-structure.yaml` and `databricks-mapping.md` exist for the target org, and the unit appears in
  both (from `discover-org-structure`/`map-org-pattern`, or `discover-business-unit`). If the unit does
  not exist, stop and point at `discover-business-unit`.
- [ ] The org's `pattern-definition.md` has been read — apply its shape rules mechanically, as
  `map-org-pattern`/`discover-business-unit` do; invent no variation for this tier.
- [ ] Real deployed state is known: which of the unit's tiers have a scaffolded
  `pattern<NN>_units_<unit_key>.tf` under `<infra-repo>/infrastructure/`, and whether each has actually
  merged and applied (not just an open PR) — via `terraform output workspace_urls` / the Account
  Console, or ask the user. This, not `org-structure.yaml`'s `environments` list (which can include
  tiers requested but never built), is what ordering is validated against.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Confirm the target tier
- [ ] Step 2: Update org-structure.yaml
- [ ] Step 3: Update databricks-mapping.md
- [ ] Step 4: Validate
```

### Step 1: Confirm the target tier

1. **Which tier?** Ask (via `AskUserQuestion`, one question at a time) which tier the unit should get
   next. If it is already in the unit's `environments` list, this is "deploy the one still missing."
   If not, it is a genuine scope change — confirm the user wants to expand this unit's environment
   footprint (mirrors `discover-org-structure` item 9's per-unit environments pass) before recording it.
2. **Region** — only if the org has more than one region in scope and this tier needs one other than
   `environment_regions[<tier>]`; record as a `region_overrides` entry on the unit, as
   `discover-business-unit` item 4 does.
3. **Ordering check — verify, don't ask:** every tier *lower* than the requested one that this unit
   needs must already be deployed (merged + applied, `RUNNING`) per the real-state prerequisite. If a
   lower tier is only planned, or its PR is open but unmerged, **stop** and say so — no skipping to
   `stg`/`prod` before `dev` (or `stg`) is real infrastructure, the same rule
   `plan-org-deployment`'s Step 2 ordering rule 2 enforces for a whole-org rollout.

### Step 2: Update org-structure.yaml

If the tier was not already in the unit's `environments` list, append it (same entry, same unit —
additive, not a new `business_units`/`shared_departments` entry). Add a `region_overrides` entry only
if Step 1 item 2 surfaced one.

### Step 3: Update databricks-mapping.md

Update the unit's row (or add one, depending on the doc's table shape) with the new tier's planned
workspace name (`<org>_<bu_key>_<env>`), catalogs "none yet — via `discover-line-of-business` /
`deploy-line-of-business`," groups/grants "pending catalogs." State the real infra count this adds
(one more workspace, plus a DR standby if `org-structure.yaml`'s `dr` block covers this tier).

### Step 4: Validate

Re-read both files. Check: the tier is in `organization.environment_tiers`; every lower tier is
deployed per real state; no `lines_of_business` entry was added; YAML still parses. Fix and re-check
until all pass.

## Outputs

### Files changed

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — tier appended to the unit's `environments` (if new), optional `region_overrides` entry.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — the tier's planned workspace.

### Report to the user

- Unit, new tier, unit_key `<bu_key>_<env>`, planned workspace name, region.
- Ordering check result, with the evidence used (scaffolded files, `terraform output`, PR state).
- Real infra count added.
- Next step: `deploy-environment-tier`.

## Verification

- Read `org-structure.yaml` back and confirm the tier is in the unit's `environments`.
- Read `databricks-mapping.md` back and confirm the planned `<org>_<bu_key>_<env>` workspace.
- The lower-tier deployment state was read from real repo/Terraform state, not inferred.

## Rules

### Always

- Verify ordering against real repo/Terraform state (scaffolded files, `terraform output`, open PRs),
  not `org-structure.yaml`'s stated list, which can lag reality.
- Ask one question at a time via `AskUserQuestion`.
- Keep examples generic — the repos are public.

### Never

- Never invent a tier the user did not confirm — a tier missing from `org-structure.yaml` is a real
  scope question (Step 1 item 1), not something to add silently as "the natural next one."
- Never let a higher tier jump ahead of a lower one that is not actually deployed yet.
- Never add a `lines_of_business` entry for this tier — catalogs are created per tier via
  `discover-line-of-business` / `deploy-line-of-business` and never carry over from a lower tier.
- Never write to any `*.auto.tfvars` file or run any scaffold script — `deploy-environment-tier` makes
  the real edit.
- Never decide or change the org's pattern; if it does not fit, that is a `map-org-pattern` conversation.

## Known issues

- **One workspace per (BU × environment tier).** Under `01-pattern` (and any pattern with dedicated
  per-unit workspaces) each tier is its own Terraform unit — own `unit_key` (`<bu_key>_<env>`), own
  workspace, own scaffolded file (as in `docs/examples/organization/01-pattern/meridian-financial/databricks-mapping.md`'s
  `retail-dev`/`retail-stg`/`retail-prod`). `deploy-business-unit` deploys only a unit's first tier;
  this skill and `deploy-environment-tier` handle every tier after that.
- A catalog at a lower tier does not exist at the new tier; it is created there separately once the
  new workspace is `RUNNING`. See
  [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [`docs/known-issues/two-phase-unit-rollout.md`](../../../docs/known-issues/two-phase-unit-rollout.md) — read: why the tier's catalogs follow in later PRs.
