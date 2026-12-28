---
name: build-pattern-module
description: Defines and builds a new reusable organization pattern (its definition doc, Terraform module, and per-unit scaffolding when units need dedicated workspaces), validates it with throwaway data, and registers it in the pattern registry. Use when map-org-pattern finds that no existing pattern fits an org's needs. Not for mapping an org onto an existing pattern (use map-org-pattern).
metadata:
  layer: organization
  kind: workflow
  risk: writes-code
  requires: []
---

# Build a pattern module

## Goal

Produce a new, reusable pattern — not tied to any one org — that `map-org-pattern` (for this org
and any future one with a similar shape) can map onto: its `pattern-definition.md`, its Terraform
module(s), any scaffolding, validated and registered in `patterns.md`. It builds the pattern's
*mechanism* only: it never creates a specific organization unit's data, never edits any org's
`org-structure.yaml` or mapping doc, and never applies Terraform.

## When to use

### Use when

- `map-org-pattern` determined that no pattern in `docs/organization/patterns.md` fits the org
  being mapped.

### Do not use when

- An existing pattern fits — map onto it with `map-org-pattern`.
- The request is to add a unit to an existing pattern — use `deploy-organization` or
  `discover-business-unit` then `deploy-business-unit`.
- The request is a standalone workspace or catalog outside any pattern — use `create-workspace` or
  `create-catalog`.

## Inputs

### From the user

- **Workspace strategy** — dedicated workspace per unit, or units sharing a workspace; decides
  whether a per-unit provider and scaffold script are needed. No default: ask.
- **Catalog/schema granularity** — LOB as catalog (like `01-pattern`), schema in a shared catalog,
  or other; and the schema/medallion layout. Suggest `01-pattern`'s shape.
- **Group/grant shape** — `reader`/`writer`/`owner` triad or a different role vocabulary, plus any
  cross-unit access needs. Suggest the triad.
- **Anything beyond workspace/catalog/group/grant** — volumes or a primitive no pattern uses yet.
- **Per-unit provider wiring** (dedicated-workspace patterns only) — self-contained or
  root-declared; default self-contained.

### From the repo

- `docs/organization/patterns.md` (in the infra repo) — the registry, including its
  folder-vs-identifier naming note, and the highest existing pattern number.
- Every existing `docs/organization/<NN>-pattern/pattern-definition.md` and its Terraform module,
  e.g. `modules/organization/01-pattern/main.tf` and `modules/organization/01-pattern/providers.tf`.
- Primitive modules `modules/workspace`, `modules/catalog`, `modules/group`, `modules/volume`.
- `infrastructure/scripts/add-pattern01-unit.sh` — the scaffold-script example to mirror.
- `${CLAUDE_SKILL_DIR}/templates/` — pattern 01 as shipped by the accelerator, so a new infra
  repo starts with it: `infrastructure/` (module and scaffold script, whole files), `append/`
  (the root `pattern01_units` variable), `repo/` (its `pattern-definition.md`), and `seed/`
  (`patterns.md` and an empty `pattern01_units.auto.tfvars`, written once and then owned by the
  infra repo). `scripts/check_template_drift.py` checks every folder but `seed/`.

### From upstream skills

- `map-org-pattern` — the org's needs and the claim that no existing pattern fits.

## Prerequisites

- [ ] `map-org-pattern` reported that no existing pattern fits — and you re-checked
  `docs/organization/patterns.md` yourself rather than trusting the claim. A pattern covers the
  need more often than it first appears (a "shared workspace" requirement might just mean the
  units don't need `01-pattern`'s per-unit compute isolation). With only `01-pattern` defined, the
  check is usually quick.
- [ ] Every existing pattern's `pattern-definition.md` and module are read, so the new one reuses
  the same primitive modules and conventions (naming, committed tfvars, PR-only apply) instead of
  inventing parallel idioms.
- [ ] Terraform is initialized for the infra repo's `infrastructure/` (established by
  `scaffold-infrastructure` and `setup-local-env`).

## Workflow

Every pattern has **two spellings** of its name — never conflate them:

- **Folder name**: zero-padded, hyphenated ordinal — `01-pattern`, `02-pattern`, ... Used for
  `docs/organization/<NN>-pattern/` and `infrastructure/modules/organization/<NN>-pattern/`.
- **Terraform identifier stem**: the same ordinal without the hyphen — `pattern01`, `pattern02`,
  ... Used wherever an HCL identifier or a filename tied to one is needed (Terraform identifiers
  can't start with a digit or contain a hyphen): `var.pattern<NN>_units`,
  `module "pattern<NN>_unit_<unit_key>"`, `infrastructure/pattern<NN>_units_<unit_key>.tf`,
  `infrastructure/scripts/add-pattern<NN>-unit.sh`.

`<NN>-pattern` and `pattern<NN>` below are the *same* new pattern; pick the number once (Step 2)
and use it consistently in both spellings.

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather the new pattern's shape
- [ ] Step 2: Assign the number and write the definition
- [ ] Step 3: Build the Terraform module
- [ ] Step 4: Validate with throwaway data (never apply)
- [ ] Step 5: Register the pattern
```

### Step 1: Gather the new pattern's shape

Ask (do not assume) each user input above, grounded in what the org actually needs, not abstract
design preference:

1. **Workspace strategy.** Dedicated workspace per unit (real compute/network isolation), or a
   shared workspace with isolation entirely via catalogs/schemas/groups (like the original
   independent path)? Only the former needs the per-unit-provider mechanism; the latter is a plain
   `for_each`, no scaffold script, with the new pattern's own catalog/naming shape.
2. **Catalog/schema granularity** and the schema/medallion layout inside each catalog.
3. **Group/grant shape** and any cross-unit access needs (see Step 3 for how `01-pattern` handles
   them).
4. **Anything beyond workspace/catalog/group/grant.** Flag plainly if the org needs something no
   pattern's Terraform supports yet (e.g. ABAC/masking) rather than inventing resources for it.

### Step 2: Assign the number and write the definition

- Next `NN` = one past the highest number in `patterns.md`'s table (e.g. `02` if only
  `01-pattern` exists).
- Write `<infra-repo>/docs/organization/<NN>-pattern/pattern-definition.md`, following
  `01-pattern/pattern-definition.md`'s structure (Shape / Where it's implemented / Known
  limitations / Status / First instance) — every section, not an abbreviated version.

### Step 3: Build the Terraform module

- Create `infrastructure/modules/organization/<NN>-pattern/` with
  `versions.tf`/`variables.tf`/`main.tf`/`outputs.tf`, flat in that one directory (no nested
  subfolder, matching `01-pattern`). Compose primitive modules via relative `source` paths (two
  levels up from `modules/organization/<NN>-pattern/` reaches `infrastructure/modules/`, e.g.
  `../../workspace`; see `modules/organization/01-pattern/main.tf`). Never reimplement
  `databricks_catalog`/`databricks_mws_workspaces`/etc. logic a primitive already covers.
- **Per-unit dedicated workspaces** → the module needs its own catalog-scoped `databricks`
  provider per unit. Pick one wiring deliberately, weighing the trade-off:
  - **Self-contained** (`01-pattern`'s design; prefer unless cross-unit grants matter more): the
    module declares `provider "databricks" { alias = "this_unit", host = var.workspace.host, ... }`
    internally (see `modules/organization/01-pattern/providers.tf`). Verified empirically
    (`terraform validate`/`plan`) to be legal as long as the caller never uses `count`/`for_each`
    on the module block — each unit gets its own distinctly named block, never a loop. No
    root-level provider file; per unit only `infrastructure/pattern<NN>_units_<unit_key>.tf` (the
    module call), generated by `infrastructure/scripts/add-pattern<NN>-unit.sh` (mirrors
    `add-pattern01-unit.sh`, renamed throughout: `module "pattern<NN>_unit_<unit_key>"`,
    `var.pattern<NN>_units`). Cross-unit access (another unit's group reading this unit's catalog)
    must then be an input on *this* unit's module call — mirror `01-pattern`'s `extra_grants` (a
    list of `{catalog_key, group_name, privileges}`, merged into the same `databricks_grants`
    resource as the catalog's own reader/writer/owner triad; Databricks allows only one grants
    resource per securable, so it cannot be a second resource).
  - **Root-declared** (if cross-unit-grant ergonomics matter more than one root file per unit): a
    `provider "databricks" { alias = "<unit_key>" ... }` block in
    `infrastructure/pattern<NN>_providers.tf`, passed in via `providers =
    { databricks = databricks.<unit_key> }`. Each unit's provider stays nameable from the root, so
    a cross-unit grant can be a standalone resource in `infrastructure/pattern<NN>_cross_grants.tf`
    naming that provider — simpler cross-grants, one more root file per unit.
- **Shared workspace** → no per-unit provider: a single `infrastructure/pattern<NN>.tf` with a
  normal `for_each` module/resource block (same idiom as the independent path's `catalogs.tf`).
  Skip the scaffold script; there is no per-instance Terraform limitation to work around.
- Add root `variables.tf` entries: `var.pattern<NN>_units`, and only for the root-declared option a
  `var.pattern<NN>_unit_auth` map for host/profile. Include naming-convention `validation` blocks
  mirroring `01-pattern`'s (prod-only enforcement, same regex family), adapted to this pattern's
  catalog key shape.

### Step 4: Validate with throwaway data (never apply)

1. Run `terraform validate` on the full config.
2. Scaffold (if applicable) and populate a **throwaway unit** — a fake `unit_key` with placeholder
   data — and run `terraform plan -target=module.pattern<NN>_unit_<throwaway_key>` (or the
   equivalent resource address for a shared-workspace pattern). Require a clean plan (N resources
   to add, 0 errors). If the pattern has a cross-unit-access notion, test it with two throwaway
   units, one referencing the other's group output.
3. **Remove every throwaway artifact**: the generated per-unit file, any root-declared
   provider-alias block, any temporary `*.auto.tfvars`. Re-run `terraform validate` to confirm
   nothing is left dangling.
4. Run a full, untargeted `terraform plan` and confirm it fails (if at all) only where it already
   failed before this pattern was added — zero regressions to the independent path or any other
   pattern.

If any check fails, fix the module and repeat from 1.

### Step 5: Register the pattern

Add a row to `docs/organization/patterns.md`'s table: pattern name (`<NN>-pattern`, linked to its
`pattern-definition.md`), one-line strategy, Terraform module path, scaffold script (or
"none — shared workspace" if Step 3 skipped it), status (`Built + validated, not applied`).

## Outputs

### Files changed

- `<infra-repo>/docs/organization/<NN>-pattern/pattern-definition.md` — new, committed.
- `infrastructure/modules/organization/<NN>-pattern/` (`versions.tf`, `variables.tf`, `main.tf`,
  `outputs.tf`, plus `providers.tf` for a self-contained provider) — new, committed.
- `infrastructure/scripts/add-pattern<NN>-unit.sh` — new, only for dedicated-workspace patterns.
- `infrastructure/pattern<NN>_providers.tf` — new, only for the root-declared option.
- `infrastructure/pattern<NN>.tf` — new, only for a shared-workspace pattern.
- `infrastructure/variables.tf` — `var.pattern<NN>_units` (and `var.pattern<NN>_unit_auth` if
  root-declared) with `validation` blocks.
- `docs/organization/patterns.md` — one new row.

### Report to the user

- Pattern number, strategy, and provider-wiring choice with its trade-off.
- `terraform validate` and throwaway `plan` results, confirmation that throwaway artifacts were
  removed, and the untargeted-plan regression check.
- The new `patterns.md` row; hand back to `map-org-pattern`.

## Verification

- `terraform validate` passes after cleanup.
- `git status` in the infra repo shows no throwaway per-unit file, provider block, or
  `*.auto.tfvars` left behind.
- The new row is present in `patterns.md` and its links resolve.

## Rules

### Always

- Re-verify against `patterns.md` yourself before Step 1.
- Compose the primitive modules (`modules/workspace`, `modules/catalog`, `modules/group`,
  `modules/volume`).
- Use `<NN>-pattern` for folders and `pattern<NN>` for identifiers.
- Register the pattern (Step 5); an unregistered pattern is invisible to every future
  `map-org-pattern` run and risks a duplicate being built.

### Never

- Never define a new pattern when `map-org-pattern` should have reused an existing one.
- Never apply Terraform, locally or otherwise; only validate and plan with throwaway data.
- Never reimplement resource logic a primitive module already provides.
- Never use the folder spelling in a variable or module name; it fails outright.
- Never leave throwaway validation artifacts in the repo once Step 4 is done.
- Never invent Databricks capability this project doesn't have anywhere yet (row/column masking,
  service-principal groups, multi-cloud); say so plainly.

## Known issues

- Provider blocks cannot be generated with `for_each`, which is why dedicated-workspace patterns
  need a per-unit scaffold script — see
  [default-provider-target.md](../../../docs/known-issues/default-provider-target.md).
- Any dedicated-workspace pattern inherits the two-PR rollout for brand-new units; record it in the
  pattern's Known limitations — see
  [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [default-provider-target.md](../../../docs/known-issues/default-provider-target.md) — read:
  the one-workspace-per-provider limitation.
- [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md) — read:
  workspace-then-catalogs rollout for dedicated-workspace units.
- `<infra-repo>/docs/organization/patterns.md` — read: the registry and naming note.
- `<infra-repo>/docs/organization/01-pattern/pattern-definition.md` — read: structure to follow.
- `infrastructure/modules/organization/01-pattern/` (`main.tf`, `providers.tf`) — read: the
  working module example.
- `infrastructure/scripts/add-pattern01-unit.sh` — read: the scaffold script to mirror.
- `${CLAUDE_SKILL_DIR}/templates/` — read: the shipped pattern 01 (copied into a new infra repo;
  `seed/` once, the rest kept in sync by `scripts/check_template_drift.py`).
