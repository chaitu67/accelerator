---
name: manage-organization
description: Routes any Databricks organization-structure request (model a new org, add a business unit, add a line of business, promote a unit to a new environment tier) to the one skill that applies, based on what exists in the repo. Use when the user wants to set up, grow, or change an organization's structure and the specific skill is not obvious. Not for doing the work itself (use the routed skill).
metadata:
  layer: organization
  kind: router
  risk: read-only
  requires: []
---

# Manage organization (router)

## Goal

Be the single front door for setting up or growing a Databricks organization's structure: read the
request, check real repo state, and hand off to the one skill that applies, so the user never
needs to know the internal skill names. It never discovers, maps, plans, or deploys anything
itself; every one of those actions belongs to the skill Step 1 identifies.

## When to use

### Use when

- The user wants to set up, grow, or modify a Databricks organization's structure and it is not
  already obvious which specific skill applies.
- The user describes a brand-new org, a new business unit or department, a new line of business
  (catalog), or a new environment tier for an existing unit, without naming a skill.

### Do not use when

- The user already named the specific skill or the request plainly matches one — invoke it
  directly (for example `discover-org-structure` or `deploy-business-unit`).
- The request is a standalone workspace, catalog, grant, or volume outside any organization
  model — use `create-workspace`, `create-catalog`, `manage-catalog-access`, or `create-volume`.

## Inputs

### From the user

- **The request** — what they want to change about the org; needed to pick the route. No default.
- **Which org, business unit, and tier** — needed when more than one exists; ask, never guess.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/` in the `databricks` repo — which of
  `org-structure.yaml`, `databricks-mapping.md`, `deployment-plan.md` exist, and whether the plan
  has unchecked lines.
- Scaffolded `pattern<NN>_units_<unit_key>.tf` files and real Terraform/PR state — whether a
  unit and its tiers are actually deployed and `RUNNING`.

### From upstream skills

- None.

## Prerequisites

- [ ] The sibling `databricks` repo is present next to `accelerator` (established by
  `clone-sibling-repos`).

## Workflow

The family this router covers:

```
discover-org-structure     -- brand-new org, from nothing            -> org-structure.yaml
map-org-pattern     -- decide/apply a pattern for that org    -> databricks-mapping.md
plan-org-deployment   -- sequence the whole org's rollout       -> deployment-plan.md
deploy-organization        -- execute the next plan line, PR it     -> real infra, one PR at a time

discover-business-unit -> deploy-business-unit        -- add ONE new BU/department to an org that already exists
                                                         (workspace only, its first environment tier)
discover-line-of-business -> deploy-line-of-business  -- add ONE new LOB/catalog to a (BU x tier) that's already RUNNING
discover-environment-tier -> deploy-environment-tier  -- promote an existing BU to ONE new environment tier
                                                         (workspace only, once its lower tier(s) are deployed)
```

The business-unit, line-of-business, and environment-tier pairs are the incremental, day-two
siblings to the whole-org pipeline (`discover-org-structure` through `deploy-organization`):
re-discovering and re-mapping an entire org every time the user just wants to add one BU, one
catalog, or one tier would be wasteful and risks re-litigating already-settled decisions.

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Work out which skill applies
- [ ] Step 2: Hand off to it
```

### Step 1: Work out which skill applies

Do not ask the user "which skill do you want". Infer it from what they said plus real files on
disk. Check, in order:

| # | Real state and request | Route to |
|---|---|---|
| 1 | No `docs/organization/<NN>-pattern/<org-slug>/` folder with `org-structure.yaml` exists for this org (brand-new org, or a structure never modeled here) | `discover-org-structure` |
| 2 | `org-structure.yaml` exists but no `databricks-mapping.md` for that org | `map-org-pattern` |
| 3 | `databricks-mapping.md` exists but no `deployment-plan.md`, and the user wants to build the *whole* org as originally modeled | `plan-org-deployment` |
| 4 | `deployment-plan.md` exists with unchecked lines, and the user wants to execute the next one | `deploy-organization` |
| 5 | Org already discovered and mapped (`org-structure.yaml` + `databricks-mapping.md` both exist), and the user wants a business unit or department not yet in `org-structure.yaml` | `discover-business-unit` first, then `deploy-business-unit` |
| 6 | The named business unit exists, and the user wants to add a line of business/catalog to it (or give a flat unit its first catalog) — only once that unit's target tier workspace is confirmed `RUNNING`; if it is not, this is really case 5 or 7 | `discover-line-of-business` first, then `deploy-line-of-business` |
| 7 | The named business unit exists with at least one tier deployed, and the user wants another environment tier (for example a `dev`-only unit now wants `stg`/`prod`) | `discover-environment-tier` first, then `deploy-environment-tier` |

If more than one reading is plausible (for example the org and the named BU both exist, but it is
unclear whether the user means "add a new BU" or "add a LOB to the existing one"), ask one
clarifying question with `AskUserQuestion` rather than guessing.

### Step 2: Hand off to it

Invoke the identified skill directly. Carry forward whatever the user already said in this
conversation so that skill does not re-ask it. Do not re-implement any part of its interview,
mapping, planning, or deployment logic.

## Outputs

### Files changed

- None.

### Report to the user

- Which skill applies and the repo state that decided it (which files exist for which org).
- Any clarifying question still open before the hand-off.

## Verification

- The route matches the table row whose state was confirmed by reading the actual files
  (`org-structure.yaml`, `databricks-mapping.md`, `deployment-plan.md`, scaffolded
  `pattern<NN>_units_<unit_key>.tf` files, open PRs), not by the conversation alone.

## Rules

### Always

- Base the routing decision on actual files on disk and real Terraform/PR state.
- Ask when more than one org, BU, or tier fits an ambiguous request.
- Let the routed skill run its own prerequisite checks; this router only picks the door, it does
  not vouch for what is behind it.

### Never

- Never guess which org, BU, or tier the user means when the request is ambiguous.
- Never re-implement the logic of `discover-org-structure`, `map-org-pattern`,
  `plan-org-deployment`, `deploy-organization`, or the business-unit, line-of-business, and
  environment-tier skills here.
- Never invent state that is not real.
- Never skip a routed skill's own prerequisite checks because this router already looked at some
  state.

## Known issues

- None.

## References

- None.
