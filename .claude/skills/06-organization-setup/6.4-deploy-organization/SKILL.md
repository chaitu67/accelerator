---
name: deploy-organization
description: Executes the next line of an organization's deployment plan by making the real Terraform change with the org's pattern mechanism, opening a reviewed PR for it, and checking the line off. Use when the user wants to start or continue building an organization from its deployment plan, one PR at a time. Not for planning the rollout (use plan-org-deployment).
metadata:
  layer: organization
  kind: workflow
  risk: writes-infra
  requires: [plan-org-deployment, check-cicd-prerequisites]
---

# Deploy organization

## Goal

Make one unit of real change from `deployment-plan.md`, using the pattern the org's mapping says
applies, get it into a PR via `open-terraform-pr`, and check the plan line off with the PR link.
It never runs `terraform apply` — locally or otherwise — and never merges a PR: Terraform is
applied only via PR/CI.

## When to use

### Use when

- The user wants to start or continue executing an organization's `deployment-plan.md`, one
  reviewable PR at a time.
- A brand-new unit's workspace has merged and is `RUNNING`, and its catalogs follow-up is due.

### Do not use when

- No plan exists yet — use `plan-org-deployment`.
- The user wants one more unit, catalog, or tier outside the plan — use `deploy-business-unit`,
  `deploy-line-of-business`, or `deploy-environment-tier` (after their discover skills).
- A standalone workspace/catalog/grant/volume with no organization plan — use the platform skill
  directly (`create-workspace`, `create-catalog`, `manage-catalog-access`, `create-volume`).

## Inputs

### From the user

- **Which unblocked line to submit next** — needed when more than one is unblocked; PR ordering
  and pacing is the user's call, especially around `prod`. No default: ask.
- **A workspace's real URL** — needed for a catalogs follow-up; from the user or
  `terraform output workspace_urls` / the Account Console. Never fabricated.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/deployment-plan.md` — the lines and their checkbox
  state.
- `docs/organization/<NN>-pattern/pattern-definition.md` (pattern-level, one level up, not
  per-org) — exact mechanism names: the Terraform module, the scaffold script
  (`add-pattern<NN>-unit.sh`), the unit-data variable (`pattern<NN>_units.auto.tfvars`), and how
  cross-unit grants work (`01-pattern`: an `extra_grants` input on the target unit's own module
  call; a pattern that declared its provider at the root: a standalone
  `pattern<NN>_cross_grants.tf`).
- `databricks-mapping.md` — the values for each entry (workspace fields, bucket names, schemas,
  role emails).
- Current `*.auto.tfvars` and `pattern<NN>_units_*.tf` files, and open PRs (`gh pr list`).

### From upstream skills

- `plan-org-deployment` — `deployment-plan.md`.
- `open-terraform-pr` — the PR URL for the submitted line.

## Prerequisites

- [ ] `deployment-plan.md` exists under some `docs/organization/<NN>-pattern/<org-slug>/` folder
  (established by `plan-org-deployment`). If not, stop and point at `plan-org-deployment`; never
  invent a plan here.
- [ ] `check-cicd-prerequisites` passes (or already confirmed) — `open-terraform-pr` assumes the
  pipeline it submits into already exists.
- [ ] The org's `pattern-definition.md` is read; never assume `01-pattern`'s names or mechanism
  apply to a different org's plan.

## Workflow

**One unit of change** = one organization unit's workspace-and-catalogs (or the equivalent
whole-unit grouping for a differently shaped pattern), not one LOB catalog at a time. A pattern
like `01-pattern` takes an entire unit's workspace + all its LOB catalogs in one
`pattern<NN>_units.auto.tfvars` entry, so that is the natural PR granularity (the plan nests LOB
catalog lines under their unit's workspace line for this reason). A cross-unit grant line and an
independent-path line are each their own unit of change.

**Two-phase reality for a brand-new unit** (any pattern whose units have a dedicated workspace;
check its `pattern-definition.md` — `01-pattern` does). The unit's LOB catalogs use a `databricks`
provider scoped to *that unit's own workspace* (for `01-pattern`, self-contained inside the
module, parameterized by `workspace.host` in its `pattern<NN>_units.auto.tfvars` entry), which
needs a real `host`, known only once the workspace exists and reports `RUNNING`. So a brand-new
`unit_key`'s first PR contains only the workspace (a `host = null`, `catalogs = {}` entry); its
LOB catalogs are a second, follow-up PR after the first has merged and applied. Split them even if
the plan nests them as one line, and say so up front. A pattern whose units share a workspace has
no such split. See
[two-phase-unit-rollout.md](../../../../docs/known-issues/two-phase-unit-rollout.md).

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Pick the next line
- [ ] Step 2: Make the change
- [ ] Step 3: Validate the change
- [ ] Step 4: Submit via open-terraform-pr
- [ ] Step 5: Update the plan
```

### Step 1: Pick the next line

Re-read the plan's checkbox state, but do not trust it alone: a previous `deploy-organization` run
(this session or earlier) may have already submitted lines in a PR still awaiting review or merge.
Cross-check against `gh pr list` and the current `*.auto.tfvars` / `pattern<NN>_units_*.tf` files.
Then find, in order, the next line that is:

- Not already checked off.
- Not blocked by an unresolved open question on that line — surface it to the user instead of
  guessing an answer.
- Not waiting on an unmerged dependency (a cross-unit grant waiting on either unit's catalogs; a
  unit's catalogs follow-up waiting on its workspace-only PR having merged and applied).

If more than one line is unblocked, confirm with the user which to submit; never pick silently.

### Step 2: Make the change

Use the org's actual pattern mechanism names (from its `pattern-definition.md`):

- **Brand-new unit, workspace-only (first PR for this `unit_key`)**: run
  `add-pattern<NN>-unit.sh <unit_key>`. It is idempotent — confirm it actually scaffolded
  something, not "Nothing to do" for a unit expected to be new. Add the unit's
  `pattern<NN>_units.auto.tfvars` entry with `workspace = {...}` from the mapping doc,
  `workspace.host` left `null` (nothing references it yet because `catalogs` is empty — never a
  placeholder URL), and `catalogs = {}`.
- **Existing unit, catalogs follow-up**: confirm the workspace is `RUNNING` (ask the user, or
  check `terraform output workspace_urls` / the Account Console) and get its real URL. In the same
  `pattern<NN>_units.auto.tfvars` entry, set `workspace.host` to that URL and populate `catalogs`
  with the LOB catalog(s) from the mapping doc (bucket names, schemas, role emails).
- **Cross-unit grant** (pattern with a self-contained per-unit provider, like `01-pattern`):
  hand-edit the *target* unit's own `pattern<NN>_units_<unit_key>.tf` to add an `extra_grants`
  entry, per its header-comment template — the one part of a scaffolded file meant to be edited by
  hand, not regenerated. (A root-declared-provider pattern uses a standalone resource in
  `pattern<NN>_cross_grants.tf`; check its `pattern-definition.md`.)
- **Independent-path line**: run the named platform skill's gather and implement/scaffold steps,
  and stop before its own submit step; submission happens in Step 4 here instead of that skill's
  local-apply option.

Every other argument in `pattern<NN>_units_<unit_key>.tf` only ever comes from the pattern's
`add-pattern<NN>-unit.sh` scaffold, and every real value from `pattern<NN>_units.auto.tfvars`.

### Step 3: Validate the change

Confirm names match `databricks/docs/naming-conventions.md` (the pattern's `prod` `validation`
blocks enforce the same at `terraform plan`), the target workspace and region match the mapping,
and a workspace-only entry has `host = null` and `catalogs = {}`. Fix and re-check before
submitting. The real `terraform plan` runs in CI on the PR; show it to the user before any merge.

### Step 4: Submit via open-terraform-pr

Invoke `open-terraform-pr` with:

- **Branch name** describing the line, e.g. `infra/01-pattern-unit-retail-dev`,
  `infra/01-pattern-unit-retail-dev-catalogs`, `infra/01-pattern-cross-grant-risk-compliance-retail`.
- **Commit message / PR title** saying what the line does (e.g. "Create retail_dev 01-pattern
  unit workspace" or "Add brokerage/advisory catalogs to retail_dev"), never a generic placeholder.
- **PR body** referencing the `deployment-plan.md` line(s) covered, and stating explicitly when
  this is a workspace-only first phase awaiting a catalogs follow-up.

Get the PR URL back from `open-terraform-pr` before continuing.

### Step 5: Update the plan

In `deployment-plan.md`, change `- [ ]` → `- [x]` for the submitted line(s) and append the PR URL.
For a brand-new unit's workspace-only phase, **do not** check off its nested LOB catalog lines;
add a note that they wait on this PR merging/applying and the real workspace URL. The plan update
rides in the same PR `open-terraform-pr` just opened, or a small follow-up commit to the same
branch before review; never leave the plan out of sync with what was submitted.

## Outputs

### Files changed

- `infrastructure/pattern<NN>_units.auto.tfvars` — a unit's entry added or updated; committed.
- `infrastructure/pattern<NN>_units_<unit_key>.tf` — scaffolded by `add-pattern<NN>-unit.sh`
  (brand-new unit), or its `extra_grants` hand-edited (cross-unit grant); committed.
- `pattern<NN>_cross_grants.tf` — only for a root-declared-provider pattern's cross-unit grant.
- The platform skill's `*.auto.tfvars` — only for an independent-path line.
- `docs/organization/<NN>-pattern/<org-slug>/deployment-plan.md` — line checked off with the PR
  URL; **committed, not gitignored**.

### Report to the user

- The PR URL and the plan line(s) it covers.
- Whether this is a workspace-only first phase, and that the catalogs follow-up comes after merge,
  apply, and `RUNNING`.
- The CI plan summary once available, with any destroys on their own line.
- The next unblocked line(s) and any open questions blocking others.

## Verification

- `gh pr view <url>` shows the PR open with the intended files.
- After merge and apply, the workspace reports `RUNNING` (`terraform output workspace_urls` or the
  Account Console) before the catalogs follow-up starts.
- `deployment-plan.md` shows `- [x]` with the PR URL for exactly the submitted lines.

## Rules

### Always

- Reach real infra only through a PR and CI via `open-terraform-pr`; show the plan and get
  explicit approval before anything applies.
- Confirm account IDs, regions, workspace targets, and the active AWS/Databricks identity; never
  guess them.
- Follow `databricks/docs/naming-conventions.md`; link it, don't restate it.
- Keep one resource type per PR — here, one unit of change as defined above.
- Make a new instance of an existing resource type a committed `*.auto.tfvars` edit, never a CI
  workflow or repo-variable change.
- Use generic examples only (`sales`, `finance`, `analytics`); the repos are public.
- Check real repo and PR state before picking a line.

### Never

- Never run `terraform apply` (local or otherwise) or merge a PR; review/merge is human, apply is
  CI.
- Never run `terraform destroy` unless the request says so in those words.
- Never bundle a brand-new unit's workspace creation and its catalogs into one PR for a pattern
  whose units need dedicated workspaces.
- Never fabricate a workspace host/URL; get it from `terraform output` or the user, or leave it
  `null` in the workspace-only phase.
- Never hand-edit `pattern<NN>_units_<unit_key>.tf` beyond its `extra_grants` entries (if the
  pattern uses that mechanism).
- Never assume `01-pattern`'s file/variable names apply to a different org without checking its
  `pattern-definition.md`.
- Never check off a plan line before `open-terraform-pr` has returned a PR URL for it.

## Known issues

- A line can look unchecked in `deployment-plan.md` while already sitting in an open, unmerged PR
  from a prior run; always cross-check `gh pr list`.
- Brand-new dedicated-workspace units need two PRs — see
  [two-phase-unit-rollout.md](../../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [two-phase-unit-rollout.md](../../../../docs/known-issues/two-phase-unit-rollout.md) — read:
  workspace-then-catalogs rule for brand-new units.
- `databricks/docs/naming-conventions.md` — read: naming rules.
- `add-pattern<NN>-unit.sh` (in the `databricks` repo's `infrastructure/scripts/`) — execute: the
  org's pattern scaffold script for a brand-new unit.
