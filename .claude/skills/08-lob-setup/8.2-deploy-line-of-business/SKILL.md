---
name: deploy-line-of-business
description: Creates the catalog for a newly discovered line of business, or a flat unit's single catalog, by updating the existing unit tier's Terraform entry and submitting it as a PR. Use when the user wants to actually create the catalog for a newly added line of business. Not for creating the unit's workspace (use deploy-business-unit or deploy-environment-tier).
metadata:
  layer: organization
  kind: workflow
  risk: writes-infra
  requires: [discover-line-of-business]
---

# Deploy line of business

## Goal

Open a Terraform PR (sibling `databricks` repo) that adds one catalog to one (business unit ×
environment tier)'s *already-existing* `pattern<NN>_units.auto.tfvars` entry (`unit_key` =
`<bu_key>_<env>`, e.g. `flightops_dev`) — the catalogs follow-up half of the two-phase rollout,
scoped to one catalog. It never creates or re-scaffolds a unit, never touches the unit's
`pattern<NN>_units_<unit_key>.tf`, and never runs `terraform apply`.

## When to use

### Use when

- The user wants to create the real catalog for a line of business, or a flat unit's first catalog,
  that `discover-line-of-business` just recorded.

### Do not use when

- The catalog is not yet recorded — use `discover-line-of-business`.
- The unit or tier has no scaffolded file or tfvars entry — use `deploy-business-unit` (first tier),
  `deploy-environment-tier` (later tier), or `deploy-organization`.

## Inputs

### From the user

- **Target unit_key and catalog** — default: the ones `discover-line-of-business` just recorded.
- **Workspace URL** — only if not available from `terraform output workspace_urls` or the Account
  Console; no default, never fabricated.
- **Approval of the PR** — the user reviews the PR and CI plan; no default.

### From the repo

- `databricks/infrastructure/pattern<NN>_units.auto.tfvars` — the unit's existing entry, its `workspace.host` and `catalogs` map.
- `databricks/infrastructure/pattern<NN>_units_<unit_key>.tf` — existence check only.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — the catalog row (bucket, schemas, members).
- `docs/organization/<NN>-pattern/pattern-definition.md` — this org's exact file and variable names.
- `databricks/docs/naming-conventions.md` — catalog key rules.

### From upstream skills

- `discover-line-of-business` — the catalog's `databricks-mapping.md` row.
- `deploy-business-unit`, `deploy-environment-tier`, or `deploy-organization` — the unit's scaffolded file and tfvars entry.
- `check-cicd-prerequisites` — confirms the pipeline exists.

## Prerequisites

- [ ] The unit has a scaffolded `pattern<NN>_units_<unit_key>.tf` **and** a
  `pattern<NN>_units.auto.tfvars` entry (from `deploy-business-unit`, `deploy-environment-tier`, or
  `deploy-organization`). If not, point there; this skill never creates a unit.
- [ ] The unit's workspace is confirmed `RUNNING` (per `discover-line-of-business`'s check) —
  re-confirm in a fresh session rather than trusting a stale answer.
- [ ] `check-cicd-prerequisites` passes (or was already confirmed).
- [ ] The org's `pattern-definition.md` has been read; do not assume `01-pattern`'s names apply.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Get the workspace URL
- [ ] Step 2: Update the tfvars entry
- [ ] Step 3: Submit the PR
- [ ] Step 4: Record the PR
- [ ] Step 5: Validate
```

### Step 1: Get the workspace URL

If the entry still has `workspace.host = null`, get the unit's real URL from
`terraform output workspace_urls` or the Account Console — needed whether this is the unit's first
catalog or a later one. If it cannot be found, stop and ask.

### Step 2: Update the tfvars entry

In the unit's existing `pattern<NN>_units.auto.tfvars` entry:

- Set `workspace.host` to the real URL — **only if it is still `null`**; never overwrite an
  already-set host without the user confirming why it should change.
- Add the new catalog to the entry's `catalogs` map: key per `docs/naming-conventions.md` (domain =
  unit key, subdomain = LOB key; domain-only for a flat unit's catalog), with `bucket_name`,
  `schemas`, and `reader_emails`/`writer_emails`/`owner_emails` from the `databricks-mapping.md` row.

No code generation: a new catalog is a pure `pattern<NN>_units.auto.tfvars` edit (unlike a brand-new
unit's `add-pattern<NN>-unit.sh`).

### Step 3: Submit the PR

Invoke `open-terraform-pr` with:

- **Branch name**: `infra/<pattern>-unit-<unit_key>-catalog-<catalog_key>` (e.g.
  `infra/01-pattern-unit-flightops-dev-catalog-dev_flightops_crew_ops`).
- **Commit message / PR title**: "Add `<catalog_key>` catalog to `<unit_key>`" — not a generic placeholder.
- **PR body**: reference the `databricks-mapping.md` row this covers, and note if this is the unit's
  very first catalog (i.e. also the PR that finally sets a real `workspace.host`).

Get the PR URL back before continuing.

### Step 4: Record the PR

Update the catalog's `databricks-mapping.md` row with the PR URL.

### Step 5: Validate

Read the PR's CI plan: it must show only the new catalog and its schemas, groups, and grants being
created (and, for a first catalog, the host change), nothing destroyed. If not, fix the entry, push,
and re-check. Show the plan to the user; apply happens only through CI after their approval.

## Outputs

### Files changed

- `databricks/infrastructure/pattern<NN>_units.auto.tfvars` — catalog added to the unit's `catalogs` map; `workspace.host` set if it was `null`. Committed in the PR.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — PR URL recorded.

### Report to the user

- PR URL, branch name, unit_key, catalog key.
- Whether this PR also sets `workspace.host`.
- Plan summary, with any destroys on their own line.

## Verification

- `gh pr view <url>` shows the PR open with only the tfvars and mapping edits.
- The PR's CI plan shows the expected catalog creates only.
- After merge and apply, the catalog exists in the unit's workspace.

## Rules

### Always

- Reach real infra only through a PR and CI; show the plan; apply only after explicit approval.
- Confirm account IDs, regions, workspace targets, and the active AWS/Databricks identity — never guess.
- Follow `databricks/docs/naming-conventions.md` for names.
- Keep one resource type per PR: this PR is one catalog.
- Add a new catalog as a committed `*.auto.tfvars` edit, never a CI workflow or repo-variable change.
- Run once per tier's own `unit_key` for a LOB needed across several tiers.
- Keep examples generic — the repos are public.

### Never

- Never apply Terraform locally, and never `terraform destroy` unless the request says so in those words.
- Never touch a unit whose workspace is not confirmed `RUNNING`.
- Never fabricate `workspace.host` — get it from `terraform output`/the Account Console, or stop and ask.
- Never overwrite an already-set `workspace.host` with a different value without the user confirming why.
- Never re-scaffold or hand-edit `pattern<NN>_units_<unit_key>.tf` for this.
- Never assume `01-pattern`'s file/variable names apply to a different org without checking its `pattern-definition.md`.
- Never check off or mark anything "done" before `open-terraform-pr` has returned a PR URL.

## Known issues

- The catalog's provider is scoped to the unit's own workspace and needs its real host; for a
  brand-new unit this PR is the second of two. See
  [two-phase-unit-rollout.md](../../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [`docs/known-issues/two-phase-unit-rollout.md`](../../../../docs/known-issues/two-phase-unit-rollout.md) — read: the workspace-then-catalogs rule.
- `open-terraform-pr` skill — execute: commit, push, and PR mechanics.
