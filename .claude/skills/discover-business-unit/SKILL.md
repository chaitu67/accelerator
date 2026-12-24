---
name: discover-business-unit
description: Interviews the user to add one new business unit or shared department to an org that is already discovered and mapped to a pattern, recording it in the org's structure and mapping docs. Use when the user wants to add a business unit or department to an existing org. Not for discovering a whole org (use discover-org-structure) or creating its workspace (use deploy-business-unit).
metadata:
  layer: organization
  kind: workflow
  risk: writes-docs
  requires: [map-org-pattern]
---

# Discover business unit

## Goal

Add exactly one new business unit or shared department to an already-established org's
`org-structure.yaml` and `databricks-mapping.md` (in the sibling `databricks` repo), ready for
`deploy-business-unit` to create its first workspace. It never discovers a whole org, never decides
or changes the org's pattern, never asks about lines of business, and never touches Terraform.

## When to use

### Use when

- The user wants to add a new business unit or department to an org that has already been set up.
- The org is already modeled and mapped, and one more unit is needed — the common day-two case,
  split from the whole-org `discover-org-structure` → `deploy-organization` pipeline so one unit
  can be added without re-running it.

### Do not use when

- The org has no `org-structure.yaml`/`databricks-mapping.md` yet — use `discover-org-structure`
  then `map-org-pattern`.
- The unit is already recorded and needs its workspace — use `deploy-business-unit`.
- The unit needs a line of business or its first catalog — use `discover-line-of-business` then
  `deploy-line-of-business`.
- The unit exists and needs another environment tier — use `discover-environment-tier`.
- The existing pattern does not fit the new unit — that is a `map-org-pattern` conversation.

## Inputs

### From the user

- **Org** — which org the unit belongs to; ask only when more than one org folder exists. No default.
- **Unit type** — business unit or shared/cross-cutting department (a BU belongs to itself; a
  shared department needs access across other BUs' catalogs). No default.
- **Slug and display name** — the unit's identity; slug must follow the naming rules. No default.
- **Environment tiers** — subset of `organization.environment_tiers`; default: all of the org's tiers.
- **Region override** — only for a multi-region org; default: the org's `environment_regions`.
- **Data-sensitivity or isolation requirements** — recorded verbatim; default: none.
- **Shared department scope** — which existing business units it needs access across; shared
  departments only.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — existing units, `organization.environment_tiers`, `organization.regions`, `dr` block.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — the per-unit table to extend.
- `docs/organization/<NN>-pattern/pattern-definition.md` (one level up from the org's subfolder) — the pattern's shape rules for a unit.
- `databricks/docs/naming-conventions.md` — slug (`domain`) rules.

### From upstream skills

- `discover-org-structure` — the org's `org-structure.yaml` and its Step 3 schema.
- `map-org-pattern` — the org's `databricks-mapping.md`, its pattern choice, and its Step 3 table format.

## Prerequisites

- [ ] `org-structure.yaml` **and** `databricks-mapping.md` exist for the target org under
  `docs/organization/<NN>-pattern/<org-slug>/` (from `discover-org-structure`/`map-org-pattern`).
  If either is missing, stop and point there instead of inventing an org model or a pattern choice.
- [ ] The org's pattern is already chosen, and its `pattern-definition.md` has been read — apply its
  unit shape rules mechanically, as `map-org-pattern` Step 2 does; invent no variation for this unit.
- [ ] The intended slug does not already exist among `org-structure.yaml`'s `business_units` or
  `shared_departments` keys.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather the new unit
- [ ] Step 2: Update org-structure.yaml
- [ ] Step 3: Update databricks-mapping.md
- [ ] Step 4: Validate
```

### Step 1: Gather the new unit

Same interview discipline as `discover-org-structure`: **one question at a time, via
`AskUserQuestion`, never as plain chat text**, with illustrative examples plus "Other" for
open-ended fields.

1. **Business unit or shared/cross-cutting department?** (mirrors `discover-org-structure` items 2 vs. 4).
2. **Slug + display name.** Slug is lowercase, underscore-only, starts with a letter (the
   `domain` rules in `docs/naming-conventions.md` — no hyphens; they are not valid Unity Catalog
   identifier components).
3. **Which environment tiers this unit needs** — a subset of the org's own
   `organization.environment_tiers`, not necessarily all of them. Gather the *full* set the unit
   will eventually need.
4. **Region override** — ask only if the org has more than one region in scope
   (`organization.regions`) and this unit might need a non-default one for some tier; skip it
   entirely for a single-region org.
5. **Data-sensitivity or isolation requirements**, as `discover-org-structure` item 5 — record
   verbatim; flag PII or row/column-masking asks as not yet buildable rather than promising them.
6. **Shared department only:** which existing business units it needs access across. Every name
   must already exist in `org-structure.yaml`'s `business_units`; if one does not, surface it
   (it may itself need `discover-business-unit` run first).

Do not ask about lines of business: a brand-new unit always starts with zero catalogs.

### Step 2: Update org-structure.yaml

Append the new entry to `business_units` (or `shared_departments`), following
`discover-org-structure`'s Step 3 schema exactly — same fields, same shape — with
`lines_of_business` omitted entirely (not an empty list; absent, as for any BU without LOBs yet).

### Step 3: Update databricks-mapping.md

Add one row to the per-unit table (`map-org-pattern`'s Step 3 Section-1-style format):

- The unit's key and its full list of requested environments.
- Planned workspace name(s), one per tier, `<org>_<bu_key>_<env>` (e.g. `<org>_retail_dev`,
  `<org>_retail_stg`, `<org>_retail_prod`), each marked "planned, not yet deployed" except the first, which
  `deploy-business-unit` is about to create.
- Catalogs: "none yet — via `discover-line-of-business` then `deploy-line-of-business`".
- Groups/grants: "pending catalogs".
- Open gaps carried over from Step 1 item 5, if any.

State the real infra count this adds out loud: one workspace per environment tier the unit needs,
plus a DR standby if `org-structure.yaml`'s `dr` block covers one of its tiers (the same discipline
`map-org-pattern` Step 2 requires, scoped to this unit).

### Step 4: Validate

Re-read both files. Check: the slug is unique and follows the `domain` rules; every tier is in
`organization.environment_tiers`; a shared department references only existing business units;
no `lines_of_business` key was written; YAML still parses. Fix and re-check until all pass.

## Outputs

### Files changed

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — new `business_units` or `shared_departments` entry (databricks repo, committed later with the deploy PR or on its own).
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — new per-unit row.

### Report to the user

- The unit's slug, type, tiers, and any region override or shared-department scope.
- The real infra count this adds (workspaces per tier, plus DR standby if any).
- Open gaps (sensitivity asks flagged not yet buildable).
- Next step: `deploy-business-unit` for the unit's first (lowest) tier.

## Verification

- Read `org-structure.yaml` back and confirm the new entry is present with the expected fields and
  no `lines_of_business` key.
- Read `databricks-mapping.md` back and confirm the row lists every requested tier with its planned
  `<org>_<bu_key>_<env>` workspace name.

## Rules

### Always

- Ask one question at a time via `AskUserQuestion`.
- Follow `discover-org-structure`'s and `map-org-pattern`'s schemas exactly.
- Ask which org when more than one org folder exists; never guess.
- Keep examples generic — the repos are public.

### Never

- Never invent a business unit or department the user did not state.
- Never decide or change the org's pattern; if its shape does not fit this unit (e.g. it needs
  something `01-pattern` does not support), stop and say so — that is a `map-org-pattern` conversation.
- Never add a `lines_of_business` entry, even for a unit the user says will be flat — the omission
  is what "no LOB split" means; its one domain-only catalog is still `discover-line-of-business` /
  `deploy-line-of-business`'s job.
- Never write to any `*.auto.tfvars` file or run any scaffold script — `deploy-business-unit` makes
  the real edit.
- Never record a shared department's scope referencing a business unit not already in
  `org-structure.yaml`.
- Never assign an environment tier the org does not have in `organization.environment_tiers`.

## Known issues

- **One workspace per (BU × environment tier).** `org-structure.yaml` records one entry per unit
  with a single `environments` list, but under `01-pattern` (and any pattern with dedicated per-unit
  workspaces) each listed tier becomes its **own separate Terraform unit**: its own workspace, own
  `unit_key` (`<bu_key>_<env>`, e.g. `retail_dev`/`retail_stg`/`retail_prod`), own scaffold run,
  own `pattern<NN>_units.auto.tfvars` entry — confirmed against
  `meridian-financial/databricks-mapping.md`'s Section 1 (`retail-dev`, `retail-stg`, `retail-prod`
  are three distinct workspaces). This skill records all tiers; `deploy-business-unit` creates only
  the **first** (lowest); each later tier goes through `discover-environment-tier` then
  `deploy-environment-tier`, one at a time, `dev` before `stg` before `prod`.
- Lines of business are added later, one at a time, only once the unit's workspace is real and
  `RUNNING` — see [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [`docs/known-issues/two-phase-unit-rollout.md`](../../../docs/known-issues/two-phase-unit-rollout.md) — read: why a new unit's workspace and catalogs land in separate PRs.
- `databricks/docs/naming-conventions.md` — read: slug and naming rules (sibling repo).
