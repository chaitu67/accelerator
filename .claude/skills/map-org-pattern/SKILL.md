---
name: map-org-pattern
description: Maps a discovered organization model onto Databricks workspaces, catalogs, schemas, and groups by choosing an existing organization pattern that fits, or having a new one built when none does, and writes the mapping document. Use when the user has an org model and asks how it should become Databricks resources. Not for sequencing the rollout (use plan-org-deployment).
metadata:
  layer: organization
  kind: workflow
  risk: writes-docs
  requires: [discover-org-structure]
---

# Map organization to a Databricks pattern

## Goal

Decide *which pattern applies* (reuse an existing one, or define a new one via
`build-pattern-module`) and, given that pattern, the *shape* (which workspaces, catalogs/schemas,
groups/grants), then write it to `databricks-mapping.md`. It does not decide the rollout order or
make any real edit (that is `plan-org-deployment` / `deploy-organization`), and does not run
Terraform.

## When to use

### Use when

- The user has an org model (`org-structure.yaml`) and wants to know how it should become
  workspaces, catalogs, schemas, and groups.
- An org model changed and its mapping must be brought up to date.

### Do not use when

- No `org-structure.yaml` exists yet — use `discover-org-structure`.
- The mapping exists and the user wants an ordered rollout plan — use `plan-org-deployment`.
- The org is already mapped and the user wants one more business unit — use
  `discover-business-unit` then `deploy-business-unit`.

## Inputs

### From the user

- **Confirmation of the pattern choice** — needed when the org model is ambiguous about the shape
  it needs; default to the simplest fitting *existing* pattern.
- **Scope decisions** — whether to scope down once the real workspace count and cost are stated;
  default is the pattern's full shape.
- **Schema layering** — only if `sensitivity_notes` imply something other than
  `bronze`/`silver`/`gold`; default `bronze`/`silver`/`gold`.

### From the repo

- `<infra-repo>/docs/organization/01-pattern/<org-slug>/org-structure.yaml` (default location, or
  wherever it lives) — the org model.
- `<infra-repo>/docs/organization/patterns.md` — read in full: every pattern defined so far, its
  strategy, and which Terraform module/scaffold script realizes it.
- `docs/organization/<NN>-pattern/pattern-definition.md` for each candidate pattern — its shape
  and rules.
- `docs/naming-conventions.md` — read in full; every proposed name must satisfy it, not
  approximate it.
- The platform skills' `SKILL.md` files (`create-workspace`, `create-catalog`,
  `manage-catalog-access`, `create-volume`) — what those modules can actually do today.

### From upstream skills

- `discover-org-structure` — `org-structure.yaml`.
- `build-pattern-module` — a newly built and registered pattern, when none fit.

## Prerequisites

- [ ] `org-structure.yaml` exists for this org (established by `discover-org-structure`). If not,
  stop and point at `discover-org-structure`; never invent an org model here.
- [ ] `patterns.md`, `docs/naming-conventions.md`, and the platform skills above are read or
  already in context.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Pick or define the pattern
- [ ] Step 2: Instantiate the pattern's shape
- [ ] Step 3: Write the mapping
- [ ] Step 4: Validate
```

### Step 1: Pick or define the pattern

Compare the org model's stated needs (workspace/compute isolation, catalog/LOB granularity,
cross-unit access, any sensitivity/isolation flags) against every pattern in `patterns.md`:

- **An existing pattern fits** when its shape (per its `pattern-definition.md`) genuinely matches.
  Do not force-fit an org onto `01-pattern`'s "workspace per unit × env, LOB = catalog" shape just
  because it exists, if the org needs something structurally different (a single shared workspace
  with catalog-only isolation, or units that need no per-unit compute isolation). A pattern that
  does not fit produces the wrong infrastructure as surely as inventing one would.
- **No existing pattern fits** → invoke `build-pattern-module` to define and scaffold the next
  one. Do not map onto a not-yet-built pattern: `build-pattern-module` must finish (module built,
  validated via `terraform validate`/a throwaway-unit `plan`, registered in `patterns.md`) before
  Step 2.
- **The org model is ambiguous** about its shape (no sensitivity/isolation flags either way) →
  default to the simplest fit among *existing* patterns and ask the user to confirm, rather than
  guessing toward the more complex option or defining a new pattern speculatively.

Record which pattern applies (e.g. `01-pattern`); everything below and in `plan-org-deployment` /
`deploy-organization` is scoped to it. If `org-structure.yaml` lives under a different pattern's
folder than the one chosen (e.g. the default `01-pattern/`), move it and any of the org's
already-written docs into `docs/organization/<pattern>/<org-slug>/` now.

### Step 2: Instantiate the pattern's shape

Apply the chosen pattern's `pattern-definition.md` mechanically against `org-structure.yaml`.
Do not re-derive its rules, and do not bend them beyond what the pattern parameterizes: a genuine
mismatch means Step 1 picked the wrong pattern, not that the pattern needs a one-off exception.

For `01-pattern`, for every business unit and shared department, and every environment tier listed
under it:

- **One dedicated workspace per (unit × environment tier)**, with `display_name`
  `<org>_<bu_key>_<env>` per `<infra-repo>/docs/naming-conventions.md` (e.g. `<org>_retail_dev`). The Terraform `unit_key` itself must be underscore-only, no hyphens (a
  Terraform identifier rule — see `01-pattern/pattern-definition.md`). Its `aws_region` comes from
  `environment_regions[<env>]`, or the unit's own `region_overrides[<env>]` if stated — never
  unset or guessed. A single-region org has no `environment_regions` at all and every workspace
  uses that region; its absence is not a gap in that case.
- **One catalog per (unit × LOB × environment tier)**, inside that unit's workspace. Catalog
  `domain` = the unit's `key`; `subdomain` = the LOB's `key` (naming-conventions.md). A unit with
  no LOB split gets one catalog per tier (domain only).
- **A `dr` block** in `org-structure.yaml` → every unit with a tier in `dr.tiers` also gets one
  workspace-only DR standby: unit_key `<bu_key>_<tier>_dr`, `display_name` `<org>_<bu_key>_<tier>_dr`
  (e.g. `<org>_retail_prod_dr`), `aws_region` =
  `dr.region`, `catalogs = {}` permanently. This is not the two-phase "catalogs follow later" case:
  it never gets catalogs through this pipeline; data replication into it is a separate concern.
  Applies to every unit with that tier — business units and shared departments — unless the user
  narrowed the scope when asked; do not narrow it yourself.
- **Schemas**: `bronze`/`silver`/`gold` per catalog by default, unless `sensitivity_notes` imply a
  different layering need (ask, do not assume).
- **Groups per role**: the `reader`/`writer`/`owner` triad per catalog
  (`acl_<catalog_key>_<role>`). A shared department needing access across several units' catalogs
  gets **one group** with multiple cross-unit grants, each an `extra_grants` entry on the *target*
  unit's own module call (see `01-pattern/pattern-definition.md`), not a duplicated group per unit.
- **PII / sensitivity flags** carried over — flag any hard PII-masking requirement as **not yet
  buildable** (row/column `abac` masking is reserved vocabulary, not implemented anywhere in this
  project), never silently downgraded to an ordinary `reader` grant.

A different pattern's `pattern-definition.md` spells out its own equivalent rules; follow those
when a different pattern was chosen.

Compute and state the real infra count (for `01-pattern`: total workspaces, one per unit ×
environment tier — a modest 4-BU org can easily mean 15-20 real workspaces) and its cost
implication before the mapping goes further. Let the user decide whether to scope down.

### Step 3: Write the mapping

Write (or update) `<infra-repo>/docs/organization/<pattern>/<org-slug>/databricks-mapping.md`
(e.g. `01-pattern/<org-slug>/databricks-mapping.md`), structured as:

1. **Pattern used** — which one (link its `pattern-definition.md`), and why it fits this org (or
   why a new one had to be defined).
2. **Per-unit table** — columns: org unit, workspace name, catalog name(s) per environment,
   schemas, groups (with role), grants, open gaps (e.g. "PII masking requested, not yet
   buildable").
3. **Constraints carried forward** — the pattern's or the platform skills' known limitations that
   materially affect this org (e.g. `01-pattern`'s two-phase workspace-then-catalogs requirement
   for any brand-new unit, or "`manage-catalog-access`/`01-pattern` doesn't grant workspace login
   access itself"). For each *brand-new* unit, state that it needs the pattern's one-time scaffold
   script run before its data becomes a pure tfvars edit.

### Step 4: Validate

Check the doc against `org-structure.yaml` and `docs/naming-conventions.md`: every unit and tier
mapped, every workspace has one concrete `aws_region`, every `prod` name matches the convention's
pattern on paper (the same rule the pattern's `validation` blocks enforce at `terraform plan`), and
every unsupported capability is marked "not yet buildable". If a name shape the convention does
not support appears (a fourth environment tier, a unit key with uppercase or hyphens), surface the
conflict and ask; fix and re-check before finishing.

## Outputs

### Files changed

- `<infra-repo>/docs/organization/<pattern>/<org-slug>/databricks-mapping.md` — created or updated;
  **committed, not gitignored**.
- `<infra-repo>/docs/organization/<pattern>/<org-slug>/org-structure.yaml` — moved only if the
  chosen pattern differs from the folder it was written under.

### Report to the user

- Pattern chosen and why (or that `build-pattern-module` built a new one).
- Real infra count (workspaces) and cost implication.
- Open gaps (e.g. PII masking not yet buildable) and the brand-new units needing a scaffold.
- Next step: `plan-org-deployment`.

## Verification

- Read `databricks-mapping.md` back: the per-unit table covers every unit and tier in
  `org-structure.yaml`, and every listed pattern path exists in `patterns.md`.

## Rules

### Always

- Check `patterns.md` first, every time, even when the org model looks superficially different.
- State, for each brand-new unit, that the pattern's one-time scaffold script must run before its
  data becomes a pure tfvars edit — that step is load-bearing, not a footnote.
- Resolve every workspace's `aws_region` from `environment_regions`/`region_overrides`.
- Follow `<infra-repo>/docs/naming-conventions.md`; link it, don't restate it.

### Never

- Never map an org onto a pattern that doesn't genuinely fit just because it is the only (or the
  simplest) one; invoke `build-pattern-module` instead.
- Never invent a new pattern when an existing one already fits.
- Never silently shrink a pattern's shape because the infra count looks large.
- Never invent a naming pattern that deviates from `docs/naming-conventions.md`, and never quietly
  bend either the org model or the convention to fit.
- Never claim a security/isolation capability this project doesn't implement yet (row/column
  masking, service-principal groups); say "not yet buildable" and point at naming-conventions.md's
  reserved-vocabulary note.
- Never write to any `*.auto.tfvars` file or run `add-<pattern>-unit.sh` — mapping is a planning
  document.
- Never leave a workspace's region unassigned or guessed when `org-structure.yaml` names more than
  one region.

## Known issues

- An `org-structure.yaml` that predates `environment_regions` (an org discovered before the field
  existed) may list several regions with no mapping: stop and ask rather than picking one.
- Brand-new `01-pattern` units roll out in two PRs (workspace first, catalogs after it is
  `RUNNING`); carry that forward in the mapping — see
  [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md) — read: why
  a brand-new dedicated-workspace unit needs two PRs.
- `<infra-repo>/docs/organization/patterns.md` — read: the pattern registry.
- `<infra-repo>/docs/organization/01-pattern/pattern-definition.md` — read: `01-pattern`'s rules.
- `<infra-repo>/docs/naming-conventions.md` — read: naming rules.
