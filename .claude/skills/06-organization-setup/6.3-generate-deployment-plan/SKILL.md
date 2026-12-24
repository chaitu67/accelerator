---
name: plan-org-deployment
description: Turns an organization's Databricks mapping into an ordered, environment-by-environment deployment plan of units, grants, catalogs, and volumes, each annotated with what realizes it, its dependencies, and its cost and blast radius. Use when the user has a mapping and wants a sequenced plan to build it. Not for executing plan lines (use deploy-organization).
metadata:
  layer: organization
  kind: workflow
  risk: writes-docs
  requires: [map-org-pattern]
---

# Plan an organization deployment

## Goal

Produce `deployment-plan.md`: an ordered checklist of what to build, in what order, via what
mechanism, covering only the delta between what is deployed and what the mapping calls for. It
writes a plan document only: it never runs Terraform, never edits any `*.auto.tfvars` file, and
never invokes any scaffold script. Execution belongs to `deploy-organization`.

## When to use

### Use when

- The user has a `databricks-mapping.md` and wants a concrete, sequenced plan to build it.
- The mapping changed and the plan must be re-derived against current deployed state.

### Do not use when

- No mapping exists yet — use `map-org-pattern`.
- A plan exists and the user wants to execute its next line — use `deploy-organization`.
- The user wants one more unit, catalog, or tier on an existing org — use
  `discover-business-unit`, `discover-line-of-business`, or `discover-environment-tier`.

## Inputs

### From the user

- **Grouping preference** — how to order within the sequencing rules; default one BU's full
  dev-through-prod stack at a time, rather than every BU's `dev` first.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — what to build.
- `docs/organization/<NN>-pattern/pattern-definition.md` (pattern-level, one level up, not
  per-org) — that pattern's module, scaffold script, and variable names; read, never assumed.
- `databricks/infrastructure/pattern<NN>_units.auto.tfvars` (or the equivalent the pattern's
  definition names) — what units already exist.
- For the independent path: `workspaces.auto.tfvars`, `catalogs.auto.tfvars`,
  `groups.auto.tfvars`, `catalog_access.auto.tfvars`, `volumes.auto.tfvars`.
- Which `unit_key`s already have a scaffolded `pattern<NN>_units_<unit_key>.tf` versus which are
  brand new.

### From upstream skills

- `map-org-pattern` — `databricks-mapping.md`, including open questions and pending names.

## Prerequisites

- [ ] `databricks-mapping.md` exists under some `docs/organization/<NN>-pattern/<org-slug>/`
  folder (established by `map-org-pattern`). If not, stop and point at `map-org-pattern`; never
  invent a mapping here.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Diff the mapping against deployed state
- [ ] Step 2: Sequence the delta
- [ ] Step 3: Annotate each entry
- [ ] Step 4: Write the plan
- [ ] Step 5: Validate
```

### Step 1: Diff the mapping against deployed state

Read the pattern's `pattern-definition.md` and the tfvars and scaffolded files listed under
Inputs. The plan covers only the **delta**: never re-list an already-existing unit, catalog, or
group as if it still needs creating. An organization unit is realized via its pattern's module and
scaffold script, not the individual `create-workspace`/`create-catalog`/`manage-catalog-access`
skills; those stay reserved for the independent (non-organization) path, e.g. the existing
`analytics` catalog.

### Step 2: Sequence the delta

Ordering rules, in priority order:

1. **Per unit: scaffold before data before apply.** A brand-new `unit_key` needs the pattern's
   `add-pattern<NN>-unit.sh <unit_key>` run once (a real code addition — just the module block for
   a pattern like `01-pattern` with a self-contained per-unit provider, or a provider alias +
   module block for a pattern that declared its provider at the root; see its
   `pattern-definition.md`) before its `pattern<NN>_units.auto.tfvars` entry (workspace + LOB
   catalogs + role emails, or whatever the pattern's shape calls for) means anything. The
   pattern's module orders workspace-before-catalogs-before-groups-before-grants inside one unit,
   so the plan does not split one unit's resources into separate lines the way the independent
   path's `create-workspace`/`create-catalog`/`manage-catalog-access`/`create-volume` do.
2. **`dev` before `stg` before `prod`, per business unit.** Never plan `prod` for a BU before its
   `dev` (or `stg`, if it uses one) has been built and reviewed. The plan is the enforcement point
   for build-lowest-tier-first; environments are first-class throughout.
3. **Shared/cross-cutting departments' grants come after every unit they touch, as their own plan
   line.** For `01-pattern` this is an `extra_grants` entry hand-added to the *target* unit's own
   `pattern<NN>_units_<unit_key>.tf` (see its `pattern-definition.md`), not a freestanding file. A
   compliance department's grant on another BU's `prod` catalog can't be planned before both
   units' module calls exist and have run.

Within those constraints, order by whatever makes review easiest (the grouping preference input).

### Step 3: Annotate each entry

For every unit/catalog/grant/volume the mapping calls for, one plan line with:

- **What**: the exact intended name (per naming-conventions.md); call out any name still pending
  user confirmation from `map-org-pattern`.
- **Realized by**: for an organization unit, the pattern's `add-pattern<NN>-unit.sh` (new units
  only) plus its `pattern<NN>_units.auto.tfvars` entry; for a cross-unit grant, an `extra_grants`
  entry hand-added to the target unit's `pattern<NN>_units_<unit_key>.tf` (per `01-pattern`'s
  design — a pattern that declared its provider at the root would use a standalone
  `pattern<NN>_cross_grants.tf`; check its `pattern-definition.md`); for the independent path, the
  relevant platform skill (`create-workspace`, `create-catalog`, `manage-catalog-access`,
  `create-volume`).
- **Depends on**: the plan lines (if any) that must land first.
- **Blast radius**: `new real infra` (workspace — VPC/S3/IAM/compute billing), `new real storage`
  (catalog/volume — dedicated S3 bucket/IAM role), or `no new infra` (group, grant — Databricks
  account-level/metadata only, no cloud billing).
- **Open question**, if any, carried over verbatim from the mapping (e.g. an unresolved
  workspace-strategy tradeoff, a PII-masking gap).

### Step 4: Write the plan

Write (or update) `deployment-plan.md` alongside the mapping, in
`docs/organization/<NN>-pattern/<org-slug>/`:

1. **Summary** — total new units / catalogs / groups / grants / volumes, and the count of
   `new real infra` items (the number that matters for a cost conversation before anything is
   built).
2. **Ordered checklist** — Step 3's entries in Step 2's sequence, as literal checkboxes
   (`- [ ] ...`) so progress is trackable across sessions. Nest a unit's LOB catalog lines under
   its workspace line.
3. **Explicit stop points** — after every `new real infra` item and before any tier transition
   (`dev` → `stg`, `stg` → `prod`), a note to get explicit user confirmation before continuing.

### Step 5: Validate

Cross-check the plan against the mapping: every item the mapping calls for appears exactly once,
nothing it doesn't call for appears, nothing already deployed is re-listed, no `stg`/`prod` line
precedes its BU's lower tier, and every cross-unit grant follows both units it touches. Fix and
re-check until all hold.

## Outputs

### Files changed

- `docs/organization/<NN>-pattern/<org-slug>/deployment-plan.md` (in the `databricks` repo) —
  created or updated; **committed, not gitignored**.

### Report to the user

- The summary counts, especially the number of `new real infra` items.
- Open questions carried over and names still pending confirmation.
- Next step: `deploy-organization`, one reviewable PR per line via `open-terraform-pr`.

## Verification

- Read `deployment-plan.md` back and confirm each checklist line names what realizes it, its
  dependencies, and its blast radius, and that the stop points are present.

## Rules

### Always

- Diff against the real `*.auto.tfvars` state before planning.
- Read the mechanism names from the org's own chosen pattern's `pattern-definition.md`.
- Hand execution to `deploy-organization`: it picks the next line, makes the real edit, submits it
  via `open-terraform-pr`, and checks the plan off with the PR link — one reviewable PR per unit
  of change. This plan says *what* and *in what order*; CI still decides *when it applies*.

### Never

- Never list an item the mapping doesn't call for, and never omit one it does.
- Never propose `stg`/`prod` for a BU before that BU's lower tier is checked off in the same plan
  (or already deployed, per Step 1).
- Never treat this plan as authorization to run a local `terraform apply`; every real item goes
  through `open-terraform-pr` and a human-reviewed PR.
- Never re-plan an already-deployed resource.
- Never hardcode a specific pattern's mechanism names (`pattern01_units.auto.tfvars`,
  `add-pattern01-unit.sh`, ...) as if they applied to every org.

## Known issues

- A brand-new dedicated-workspace unit's line will be executed as two PRs (workspace first,
  catalogs once it is `RUNNING`), even though the plan nests them as one — see
  [two-phase-unit-rollout.md](../../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [two-phase-unit-rollout.md](../../../../docs/known-issues/two-phase-unit-rollout.md) — read: the
  workspace-then-catalogs rule `deploy-organization` applies to plan lines.
- `databricks/docs/naming-conventions.md` — read: naming rules for plan line names.
