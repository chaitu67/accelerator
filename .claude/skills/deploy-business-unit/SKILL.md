---
name: deploy-business-unit
description: Creates the workspace for the first (lowest) environment tier of a newly discovered business unit or shared department, submitted as a Terraform PR. Use when the user wants to actually create the first workspace for a newly added business unit. Not for a unit's later tiers (use deploy-environment-tier) or its catalogs (use deploy-line-of-business).
metadata:
  layer: organization
  kind: workflow
  risk: writes-infra
  requires: [discover-business-unit]
---

# Deploy business unit

## Goal

Open a Terraform PR (in the sibling `databricks` repo) that creates the workspace for the **first**
(lowest) environment tier of a unit `discover-business-unit` just recorded. Workspace only: it never
creates the unit's catalogs, never deploys a second tier, and never runs `terraform apply`.

## When to use

### Use when

- The user wants to create the real, first workspace for a business unit or shared department
  that `discover-business-unit` just added.

### Do not use when

- The unit is not yet in `org-structure.yaml`/`databricks-mapping.md` — use `discover-business-unit`.
- Any tier of the unit is already scaffolded — use `discover-environment-tier` then
  `deploy-environment-tier` for its next tier.
- The workspace is `RUNNING` and needs catalogs — use `discover-line-of-business` then
  `deploy-line-of-business`.
- A whole org is being rolled out from its `deployment-plan.md` — use `deploy-organization`.

## Inputs

### From the user

- **Target unit** — which newly discovered unit to deploy; default: the one `discover-business-unit`
  just added in this conversation.
- **Approval of the PR** — the user reviews the PR and CI plan; no default.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — the unit's `environments`, `environment_regions[<env>]`, `region_overrides[<env>]`, `dr` block.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — the unit's row (display name, root bucket, admin emails).
- `docs/organization/<NN>-pattern/pattern-definition.md` (one level up from the org's folder) — the pattern's module, scaffold script (`add-pattern<NN>-unit.sh`), and unit-data variable (`pattern<NN>_units.auto.tfvars`).
- `databricks/infrastructure/` — existing `pattern<NN>_units_<unit_key>.tf` files and `pattern<NN>_units.auto.tfvars`.
- `databricks/docs/naming-conventions.md` — tier ordering and names.

### From upstream skills

- `discover-business-unit` — the unit's `org-structure.yaml` entry and `databricks-mapping.md` row.
- `check-cicd-prerequisites` — confirms the pipeline `open-terraform-pr` submits into exists.

## Prerequisites

- [ ] The business unit exists in `org-structure.yaml`/`databricks-mapping.md` (from `discover-business-unit`).
- [ ] **No** tier of the unit has a scaffolded `pattern<NN>_units_<unit_key>.tf` under
  `databricks/infrastructure/` for any `<bu_key>_<env>`. If one exists, the unit already has a tier
  deployed or mid-flight; point at `discover-environment-tier` / `deploy-environment-tier` instead.
- [ ] `check-cicd-prerequisites` passes (or was already confirmed) — `open-terraform-pr` assumes the pipeline exists.
- [ ] The org's `pattern-definition.md` has been read for this pattern's exact mechanism names; do
  not assume `01-pattern`'s names apply without checking which pattern the org uses.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Pick the first tier
- [ ] Step 2: Scaffold the unit
- [ ] Step 3: Add the tfvars entry
- [ ] Step 4: Submit the PR
- [ ] Step 5: Record the PR
- [ ] Step 6: Validate
```

### Step 1: Pick the first tier

Choose the lowest tier in the naming-conventions ordering (`dev` < `stg` < `prod`) among the unit's
requested `environments` in `org-structure.yaml`. Never start with `stg`/`prod` while `dev` (or
`stg`, if the unit uses one) is unbuilt. The unit_key is `<bu_key>_<env>` (e.g. `flightops_dev`).

### Step 2: Scaffold the unit

Run `add-pattern<NN>-unit.sh <bu_key>_<env>` for the chosen tier (e.g. `flightops_dev`). It is
idempotent; confirm it actually scaffolded something, not "Nothing to do" for a unit expected to be
brand new. Do not hand-edit the generated `pattern<NN>_units_<unit_key>.tf`.

### Step 3: Add the tfvars entry

Add this unit_key's entry to `pattern<NN>_units.auto.tfvars`:

- `workspace = {...}` from the unit's `databricks-mapping.md` row: `display_name` (`<org>_<bu_key>_<env>`
  per `databricks/docs/naming-conventions.md`, e.g. `<org>_flightops_dev`), `aws_region` (from `org-structure.yaml`'s `environment_regions[<env>]` or
  the unit's own `region_overrides[<env>]`), `root_bucket`, `admin_emails`, and any other field the
  pattern's module schema calls for.
- `host = null` — nothing references it yet since `catalogs` is empty; never fabricate a placeholder URL.
- `catalogs = {}` — deliberately empty, even for a unit the mapping says will end up flat (no LOB
  split). Its one domain-only catalog comes later via `deploy-line-of-business`.

If `org-structure.yaml`'s `dr` block covers this tier, also add its workspace-only DR-standby entry
(unit_key `<bu_key>_<env>_dr`, `display_name` `<org>_<bu_key>_<env>_dr`, `aws_region = dr.region`,
`catalogs = {}` permanently), the DR shape `map-org-pattern` defines (Step 2) for a whole-org rollout.

### Step 4: Submit the PR

Invoke `open-terraform-pr` with:

- **Branch name**: `infra/<pattern>-unit-<bu_key>-<env>` (e.g. `infra/01-pattern-unit-flightops-dev`).
- **Commit message / PR title**: "Create `<bu_key>_<env>` `<pattern>` unit workspace" — not a generic placeholder.
- **PR body**: reference the `databricks-mapping.md` row this covers; state that this is a
  workspace-only PR awaiting a catalogs follow-up via `deploy-line-of-business`, and that any
  additional tier for this unit is a separate, later `deploy-environment-tier` run.

Get the PR URL back before continuing.

### Step 5: Record the PR

Update the unit's `databricks-mapping.md` row with the PR URL against its first tier's workspace
(e.g. "`flightops-dev`: PR #123, awaiting merge/apply"), and mark remaining requested tiers
"planned — via `deploy-environment-tier`, once this tier is deployed."

### Step 6: Validate

Read the PR's CI plan: it must show only the new workspace (and DR standby, if added) being
created, nothing changed or destroyed elsewhere. If it shows anything else, fix the tfvars entry,
push, and re-check. Show the plan to the user; merging and apply happen only through CI after their
approval.

## Outputs

### Files changed

- `databricks/infrastructure/pattern<NN>_units_<unit_key>.tf` — generated by `add-pattern<NN>-unit.sh`, committed in the PR.
- `databricks/infrastructure/pattern<NN>_units.auto.tfvars` — new workspace-only entry (and DR entry if any), committed in the PR.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — PR URL and tier status recorded.

### Report to the user

- PR URL, branch name, and unit_key.
- Plan summary, with any destroys on their own line.
- That the workspace has zero catalogs until `deploy-line-of-business` runs, and that later tiers
  go through `deploy-environment-tier`.

## Verification

- `gh pr view <url>` shows the PR open against the expected branch with the scaffolded file and tfvars entry.
- The PR's CI plan shows the expected workspace creates only.
- After merge and apply: the workspace reports `RUNNING` (`terraform output workspace_urls` or the
  Account Console). Then the next step is `discover-line-of-business` / `deploy-line-of-business`
  for this tier's first catalog.

## Rules

### Always

- Reach real infra only through a PR and CI; show the plan; apply only after explicit approval.
- Confirm account IDs, regions, workspace targets, and the active AWS/Databricks identity — never guess.
- Follow `databricks/docs/naming-conventions.md` for names.
- Keep one resource type per PR: this PR is workspaces only.
- Add a new unit as a committed `*.auto.tfvars` edit, never a CI workflow or repo-variable change.
- Keep examples generic — the repos are public.
- Check the org's own `pattern-definition.md` before using any file or variable name.

### Never

- Never apply Terraform locally, and never `terraform destroy` unless the request says so in those words.
- Never deploy more than one (business unit × environment tier) per run — the unit's first, lowest
  tier only; later tiers go through `deploy-environment-tier`.
- Never bundle catalogs into this PR — always `workspace` + `host = null` + `catalogs = {}` only,
  matching `deploy-organization`'s two-phase rule.
- Never fabricate `workspace.host` — always `null` in this skill's PR.
- Never re-scaffold a `unit_key` whose `pattern<NN>_units_<unit_key>.tf` already exists — check first.
- Never hand-edit `pattern<NN>_units_<unit_key>.tf` beyond what the scaffold produces; the only
  edits are to `pattern<NN>_units.auto.tfvars` and `databricks-mapping.md`.
- Never assume `01-pattern`'s file/variable names apply to a different org.
- Never check off or mark anything "done" before `open-terraform-pr` has returned a PR URL.

## Known issues

- **Two PRs per new unit.** The unit's catalogs need its real workspace host, so they cannot land in
  this PR; this is the same brand-new-unit, workspace-only mechanism `deploy-organization` Step 2
  uses for a whole-org rollout. See
  [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md). Tell the user
  up front.
- **One workspace per (BU × environment tier).** Under `01-pattern` (and any pattern with dedicated
  per-unit workspaces) each tier is its own Terraform unit — own `unit_key`, workspace, and
  scaffolded file. This skill creates only the first; every later tier is `deploy-environment-tier`,
  one at a time, `dev` before `stg` before `prod`, never a second run of this skill.

## References

- [`docs/known-issues/two-phase-unit-rollout.md`](../../../docs/known-issues/two-phase-unit-rollout.md) — read: why workspace and catalogs are separate PRs.
- `add-pattern<NN>-unit.sh` (named in the org's `pattern-definition.md`, in the databricks repo) — execute: scaffolds the unit's `pattern<NN>_units_<unit_key>.tf`.
- `open-terraform-pr` skill — execute: commit, push, and PR mechanics.
