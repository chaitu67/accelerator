---
name: deploy-environment-tier
description: Creates the workspace for an existing business unit's next environment tier, once confirmed by discover-environment-tier, submitted as a Terraform PR. Use when the user wants to actually create the workspace for a unit's next environment tier. Not for a brand-new unit's first tier (use deploy-business-unit) or the tier's catalogs (use deploy-line-of-business).
metadata:
  layer: organization
  kind: workflow
  risk: writes-infra
  requires: [discover-environment-tier]
---

# Deploy environment tier

## Goal

Open a Terraform PR (sibling `databricks` repo) that creates the workspace for exactly one (business
unit × environment tier) — the tier `discover-environment-tier` just confirmed — with its own
`unit_key` (`<bu_key>_<env>`), own scaffolded file, and own `pattern<NN>_units.auto.tfvars` entry. It
is the same mechanism `deploy-business-unit` uses for a first tier, applied to a later one; it never
bundles a second tier into an existing entry, never creates the tier's catalogs, and never runs
`terraform apply`.

## When to use

### Use when

- The user wants to create the real workspace for a business unit's next environment tier that
  `discover-environment-tier` confirmed.

### Do not use when

- The tier is not confirmed yet — use `discover-environment-tier`.
- The unit has no tier deployed at all — use `deploy-business-unit`.
- The tier's workspace exists and needs catalogs — use `discover-line-of-business` then
  `deploy-line-of-business`.

## Inputs

### From the user

- **Target unit and tier** — default: the ones `discover-environment-tier` just confirmed.
- **Approval of the PR** — the user reviews the PR and CI plan; no default.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — the unit's `environments`, `environment_regions[<env>]`, `region_overrides[<env>]`, `dr` block.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — the tier's row.
- `docs/organization/<NN>-pattern/pattern-definition.md` — this org's module, scaffold script, and unit-data variable names.
- `databricks/infrastructure/` — existing `pattern<NN>_units_<unit_key>.tf` files and `pattern<NN>_units.auto.tfvars`.

### From upstream skills

- `discover-environment-tier` — the confirmed tier and its `databricks-mapping.md` row.
- `check-cicd-prerequisites` — confirms the pipeline exists.

## Prerequisites

- [ ] `discover-environment-tier` confirmed this tier (in the unit's `environments` list) and verified
  every lower tier is deployed. Re-check real state yourself (scaffolded files under
  `databricks/infrastructure/`, `terraform output workspace_urls`, open PRs via `gh pr list`) rather than trusting a stale plan; a prior `discover-environment-tier`/`deploy-environment-tier` run (this
  session or earlier) may already have submitted this tier in a PR awaiting review/merge.
- [ ] No `pattern<NN>_units_<unit_key>.tf` exists for this tier's `<bu_key>_<env>`. If it does, the tier
  is deployed or mid-flight; nothing to do here — point at `discover-line-of-business` /
  `deploy-line-of-business` for its catalogs.
- [ ] `check-cicd-prerequisites` passes (or was already confirmed).
- [ ] The org's `pattern-definition.md` has been read for exact mechanism names; do not assume
  `01-pattern`'s names apply without checking which pattern the org uses.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Scaffold the tier
- [ ] Step 2: Add the tfvars entry
- [ ] Step 3: Submit the PR
- [ ] Step 4: Record the PR
- [ ] Step 5: Validate
```

### Step 1: Scaffold the tier

Run `add-pattern<NN>-unit.sh <bu_key>_<env>` for this tier (e.g. `flightops_stg`). It is idempotent;
confirm it actually scaffolded something. Do not hand-edit the generated file.

### Step 2: Add the tfvars entry

Add this unit_key's entry to `pattern<NN>_units.auto.tfvars`, from the tier's `databricks-mapping.md` row:

- `workspace = {...}`: `display_name` (`<org>_<bu_key>_<env>` per `databricks/docs/naming-conventions.md`,
  e.g. `<org>_flightops_stg`), `aws_region` (from
  `org-structure.yaml`'s `environment_regions[<env>]` or the unit's own `region_overrides[<env>]`),
  `root_bucket`, `admin_emails`, and any other field the pattern's module schema calls for.
- `host = null` — never fabricate a placeholder URL.
- `catalogs = {}` — deliberately empty. This tier's LOB catalogs (even a flat unit's one domain-only
  catalog) come later via `deploy-line-of-business` and do not carry over from the lower tier — each
  tier's catalogs are independent Unity Catalog objects.

If `org-structure.yaml`'s `dr` block covers this tier, also add its workspace-only DR-standby entry
(unit_key `<bu_key>_<env>_dr`, `display_name` `<org>_<bu_key>_<env>_dr`, `aws_region = dr.region`,
`catalogs = {}` permanently).

### Step 3: Submit the PR

Invoke `open-terraform-pr` with:

- **Branch name**: `infra/<pattern>-unit-<bu_key>-<env>` (e.g. `infra/01-pattern-unit-flightops-stg`).
- **Commit message / PR title**: "Create `<bu_key>_<env>` `<pattern>` unit workspace" — not a generic placeholder.
- **PR body**: reference the `databricks-mapping.md` row this covers; note this is a workspace-only PR
  for an existing unit's next tier, and that its LOB catalogs are a separate, later
  `deploy-line-of-business` follow-up (one run per existing LOB).

Get the PR URL back before continuing.

### Step 4: Record the PR

Update the tier's `databricks-mapping.md` row with the PR URL.

### Step 5: Validate

Read the PR's CI plan: it must show only the new workspace (and DR standby, if added) being created,
nothing changed or destroyed elsewhere. If not, fix the entry, push, and re-check. Show the plan to
the user; apply happens only through CI after their approval.

## Outputs

### Files changed

- `databricks/infrastructure/pattern<NN>_units_<unit_key>.tf` — generated by `add-pattern<NN>-unit.sh`, committed in the PR.
- `databricks/infrastructure/pattern<NN>_units.auto.tfvars` — new workspace-only entry (and DR entry if any), committed in the PR.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — PR URL recorded.

### Report to the user

- PR URL, branch name, unit_key.
- Plan summary, with any destroys on their own line.
- Next step once `RUNNING`: `discover-line-of-business` / `deploy-line-of-business` once per existing
  LOB (or once, flat, for a no-LOB-split unit).

## Verification

- `gh pr view <url>` shows the PR open with the scaffolded file and tfvars entry.
- The PR's CI plan shows the expected workspace creates only.
- After merge and apply: the workspace reports `RUNNING` (`terraform output workspace_urls` or the
  Account Console). Its catalogs do not exist yet, even though the same LOBs have catalogs at the
  unit's lower tier(s).

## Rules

### Always

- Reach real infra only through a PR and CI; show the plan; apply only after explicit approval.
- Confirm account IDs, regions, workspace targets, and the active AWS/Databricks identity — never guess.
- Follow `databricks/docs/naming-conventions.md` for names.
- Keep one resource type per PR: this PR is workspaces only.
- Add a new tier as a committed `*.auto.tfvars` edit, never a CI workflow or repo-variable change.
- Keep examples generic — the repos are public.

### Never

- Never apply Terraform locally, and never `terraform destroy` unless the request says so in those words.
- Never deploy a tier `discover-environment-tier` has not confirmed, or one whose lower tier(s) are not
  actually deployed (merged + applied) — re-verify real state, don't trust a stale plan.
- Never bundle catalogs into this PR — always `workspace` + `host = null` + `catalogs = {}` only.
- Never fabricate `workspace.host` — always `null` in this skill's PR.
- Never re-scaffold a `unit_key` whose `pattern<NN>_units_<unit_key>.tf` already exists.
- Never hand-edit `pattern<NN>_units_<unit_key>.tf` beyond what the scaffold produces.
- Never assume `01-pattern`'s file/variable names apply to a different org without checking its `pattern-definition.md`.
- Never check off or mark anything "done" before `open-terraform-pr` has returned a PR URL.

## Known issues

- **Two PRs per new tier.** The tier's catalogs need its real workspace host; they follow in later
  PRs. See [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md). Tell
  the user up front.
- **Ordering.** Tiers deploy one at a time, `dev` before `stg` before `prod`.

## References

- [`docs/known-issues/two-phase-unit-rollout.md`](../../../docs/known-issues/two-phase-unit-rollout.md) — read: workspace-then-catalogs rule.
- `add-pattern<NN>-unit.sh` (named in the org's `pattern-definition.md`, in the databricks repo) — execute: scaffolds the tier's `pattern<NN>_units_<unit_key>.tf`.
- `open-terraform-pr` skill — execute: commit, push, and PR mechanics.
