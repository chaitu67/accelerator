---
name: discover-line-of-business
description: Interviews the user to plan one new line-of-business catalog, or a flat unit's single catalog, for an existing business unit tier whose workspace is already running, and records it in the org's structure and mapping docs. Use when the user wants to add a line of business or a unit's first catalog. Not for creating the business unit itself (use discover-business-unit).
metadata:
  layer: organization
  kind: workflow
  risk: writes-docs
  requires: [map-org-pattern]
---

# Discover line of business

## Goal

Record one new catalog — a genuine line of business or a flat unit's one domain-only catalog — for
exactly one (business unit × environment tier) whose workspace is already `RUNNING`, in the org's
`org-structure.yaml` and `databricks-mapping.md` (infra repo), ready for
`deploy-line-of-business`. It never creates the business unit, never decides pattern or catalog shape
from scratch (inherited from the org's `databricks-mapping.md`/`pattern-definition.md`), and never
touches Terraform.

## When to use

### Use when

- The user wants to add a new line of business to an existing business unit.
- A unit with no LOB split needs its one flat catalog (run once with no LOB name; same mechanism,
  just no `lines_of_business` entry).
- A unit that just got a new tier needs that tier's catalogs (once per existing LOB).

### Do not use when

- The unit does not exist yet — use `discover-business-unit` then `deploy-business-unit`.
- The target tier's workspace has not been created — use `discover-environment-tier` then
  `deploy-environment-tier` (a later tier), `deploy-business-unit` (a unit's first tier), or
  `deploy-organization` (a unit that predates both).
- The catalog is already recorded and needs deploying — use `deploy-line-of-business`.

## Inputs

### From the user

- **Target unit and tier** — the single (business unit × environment tier) this catalog goes into;
  no default.
- **LOB or flat** — whether this is another LOB, the unit's one flat catalog, or the start of a split;
  the user's call, no default.
- **LOB slug and display name** — genuine LOB only; becomes the catalog `subdomain`.
- **Schemas** — default `bronze`/`silver`/`gold`.
- **Reader/writer/owner membership** — email lists for the catalog's group triad; no default.
- **Data-sensitivity or PII notes** — recorded verbatim; default none.

### From the repo

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — the unit, its own `environments`, existing `lines_of_business`.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — the unit's row to extend.
- `docs/organization/<NN>-pattern/pattern-definition.md` — catalog-shape rules (e.g. `01-pattern`: catalog `domain` = the unit's own key, `subdomain` = the LOB's key; `bronze`/`silver`/`gold` schemas by default).
- `<infra-repo>/infrastructure/pattern<NN>_units.auto.tfvars` — read only: whether the tier's entry still has `host = null`
  (expected before the unit's first catalog; tells `deploy-line-of-business` to set it).
- `docs/naming-conventions.md` — catalog and slug naming.

### From upstream skills

- `discover-org-structure` / `map-org-pattern` or `discover-business-unit` — the unit's entry and row.
- `deploy-business-unit`, `deploy-environment-tier`, or `deploy-organization` — the tier's `RUNNING` workspace.

## Prerequisites

- [ ] `org-structure.yaml` and `databricks-mapping.md` exist for the target org and the business unit
  appears in both (from `discover-org-structure`/`map-org-pattern`, or `discover-business-unit`). If
  the unit does not exist, stop and point at `discover-business-unit`.
- [ ] The target tier's workspace is merged, applied and confirmed `RUNNING` — ask the user, or
  check `terraform output workspace_urls` / the Account Console. Stop if its workspace PR is
  unmerged or unapplied, since a LOB catalog needs a real host to attach its provider to.
  `host = null` in the tfvars entry is **not** a reason to stop: it is expected until the unit's
  first catalog, and `deploy-line-of-business` sets it from the real URL in that PR.
- [ ] The org's `pattern-definition.md` has been read for catalog-shape rules.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather the catalog
- [ ] Step 2: Update org-structure.yaml
- [ ] Step 3: Update databricks-mapping.md
- [ ] Step 4: Validate
```

### Step 1: Gather the catalog

One question at a time via `AskUserQuestion`.

1. **Does this unit already split into lines of business, or is this its one flat catalog?** A unit
   with `lines_of_business` entries is just getting another; a unit with none either stays flat
   (one domain-only catalog, no `lines_of_business` entry written) or starts splitting now — the
   user's call; assume neither.
2. **Genuine LOB only:** slug + display name — underscore-only, starts with a letter; becomes the
   catalog `subdomain`, same rule as the `domain` rule in `docs/naming-conventions.md`.
3. **Confirm the single environment tier** — must be one of *this unit's own* `environments` in
   `org-structure.yaml` (not the org-wide `organization.environment_tiers`) and already have a
   `RUNNING` workspace. A unit that only asked for `dev`/`prod` cannot get a `stg` catalog here; a
   tier without a deployed workspace needs `discover-environment-tier` / `deploy-environment-tier` first.
4. **Schemas**, if different from the `bronze`/`silver`/`gold` default.
5. **Reader/writer/owner membership** (email lists) for the catalog's group triad — the standard
   `acl_<catalog_key>_<role>` triad every pattern instance creates per catalog.
6. **Data-sensitivity or PII notes** for this catalog — record verbatim; flag any masking ask as not
   yet buildable rather than promising it (as `discover-org-structure`/`discover-business-unit` do).

### Step 2: Update org-structure.yaml

- **Genuine LOB:** append to the unit's `lines_of_business` list, following
  `discover-org-structure`'s Step 3 schema.
- **Flat catalog:** write no `lines_of_business` entry — its absence is what "no LOB split" means.
  Record Step 1 item 6's sensitivity notes on the unit itself, if any.

### Step 3: Update databricks-mapping.md

Add (or extend) the unit's row with the new catalog: name (per naming-conventions.md), schemas,
groups (with role), grants, open gaps — following `map-org-pattern`'s Step 3 table format.

### Step 4: Validate

Re-read both files. Check: the tier is one of the unit's own `environments`; the catalog name
follows naming conventions (`domain` = unit key, `subdomain` = LOB key, or domain-only if flat);
no `lines_of_business` entry was written for a flat catalog; YAML still parses. Fix and re-check
until all pass.

## Outputs

### Files changed

- `docs/organization/<NN>-pattern/<org-slug>/org-structure.yaml` — new `lines_of_business` entry (genuine LOB only) or unit-level sensitivity notes.
- `docs/organization/<NN>-pattern/<org-slug>/databricks-mapping.md` — new catalog in the unit's row.

### Report to the user

- Unit, tier (unit_key `<bu_key>_<env>`), catalog name, schemas, group triad and members.
- Open gaps (masking asks flagged not yet buildable).
- Next step: `deploy-line-of-business` for this catalog.

## Verification

- Read `databricks-mapping.md` back and confirm the catalog row with its schemas and groups.
- For a genuine LOB, read `org-structure.yaml` back and confirm the `lines_of_business` entry.
- The `RUNNING` check from Prerequisites was answered by real state or the user, not assumed.

## Rules

### Always

- Ask one question at a time via `AskUserQuestion`.
- Target exactly one (business unit × environment tier) per run; a LOB needed across several tiers
  means one `discover-line-of-business` / `deploy-line-of-business` run per tier.
- Keep examples generic — the repos are public.

### Never

- Never proceed if the tier's workspace is not confirmed `RUNNING` — surface the gap plainly.
- Never invent a LOB the user did not state.
- Never create a new business unit — if the named unit is not in `org-structure.yaml`, point at
  `discover-business-unit`.
- Never write to any `*.auto.tfvars` file — `deploy-line-of-business` makes the real edit.
- Never assign this catalog an environment tier the unit itself does not have.
- Never claim a security/isolation capability this project does not implement yet (row/column
  masking) — say "not yet buildable," as `discover-org-structure`/`map-org-pattern` do.

## Known issues

- **Catalogs are per tier.** Each catalog belongs to one tier's own workspace (`unit_key` =
  `<bu_key>_<env>`, its own `pattern<NN>_units.auto.tfvars` entry) — confirmed against
  `docs/examples/organization/01-pattern/meridian-financial`'s mapping, where `retail-dev`'s catalogs are a separate set from
  `retail-prod`'s. A catalog at a lower tier does not exist at a new tier until created there.
- The tier's workspace must exist before its catalogs: see
  [two-phase-unit-rollout.md](../../../docs/known-issues/two-phase-unit-rollout.md).

## References

- [`docs/known-issues/two-phase-unit-rollout.md`](../../../docs/known-issues/two-phase-unit-rollout.md) — read: why catalogs follow the workspace in a second PR.
- `docs/naming-conventions.md` — read: catalog and group naming (sibling repo).
