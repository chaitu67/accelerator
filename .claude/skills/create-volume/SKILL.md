---
name: create-volume
description: Creates Unity Catalog volumes, managed or external, inside an existing catalog and schema for file and non-tabular storage, through Terraform with a reviewed plan before any apply. Use when the user asks to create a Unity Catalog volume. Not for catalogs or schemas (use create-catalog) or access grants (use manage-catalog-access).
metadata:
  layer: platform
  kind: capability
  risk: writes-infra
  requires: [check-prerequisites, check-cicd-prerequisites, create-catalog]
---

# Create a Unity Catalog volume

## Goal

Create one `databricks_volume` per entry — a Unity Catalog object for non-tabular files (arbitrary
files, model artifacts, images) inside an existing catalog/schema. It does **not** create the
catalog or schema, provision new buckets/IAM roles/external locations, or grant anyone privileges
on the volume.

## When to use

### Use when

- The user asks to create a Unity Catalog volume for file/non-tabular storage.
- Another volume is needed — one more entry in the committed `volumes.auto.tfvars`.

### Do not use when

- The catalog or schema does not exist — use `create-catalog`.
- The user wants `READ VOLUME`/`WRITE VOLUME` grants — not built yet (see Known issues);
  `manage-catalog-access` covers catalog/schema grants only.
- The user wants a new bucket/credential dedicated to one volume — a `create-catalog`-style
  storage-credential setup applied to a volume, a distinct design this skill does not build.

## Inputs

### From the user

Ask before touching any file.

- **Catalog** — must already have an entry in `catalogs.auto.tfvars` (via `create-catalog`). No
  default.
- **Schema** — must already exist in that catalog's `schemas` list. No default.
- **Volume name** — unique only within `catalog.schema`, but must match the volume pattern
  `<purpose>[_<subtype>]` (lowercase, starts with a letter, underscore-separated, e.g. `raw_files`,
  `model_artifacts`) from `<infra-repo>/docs/naming-conventions.md`. Enforced by a Terraform
  `validation` block on `var.volumes` unconditionally (no dev/stg/prod carve-out; volumes have no
  `environment` field), so a bad name fails at `terraform plan`. Never silently rename; show the
  pattern and ask. Default: the map-entry slug doubles as the name unless the user wants them to
  differ (e.g. slug `analytics-model-artifacts`, name `model_artifacts`); validation checks the
  effective one (`name` if set, else the slug).
- **MANAGED or EXTERNAL** (`volume_type`) — ask; do not default to EXTERNAL "for flexibility".
  Suggest MANAGED (the variable's default): simpler and sufficient unless the user must control the
  exact bucket/path (pre-existing files to mount, or a compliance requirement for a specific
  bucket).
  - **MANAGED**: files go under the owning schema's managed storage location; no bucket, IAM role,
    or storage credential — `modules/volume` just declares the `databricks_volume`.
  - **EXTERNAL**: `storage_location` must be an S3 path covered by a *registered* external
    location's storage credential; Unity Catalog validates this at apply by path prefix, not by
    requiring one external location per volume. Root `volumes.tf` defaults it to a subpath under
    the volume's own catalog's existing external location
    (`module.catalog[...].external_location_url`), since that credential already grants access.
- **`storage_location`** (EXTERNAL only, optional) — only to point at a genuinely different,
  already-registered external location. Confirm the location is registered and its credential
  covers the path (the `databricks_host` workspace's Catalog Explorer → External Locations, or
  `databricks external-locations list --profile <profile>`). Default: leave unset.
- **Comment** (optional) — the volume's purpose.

### From the repo

- `<infra-repo>/infrastructure/catalogs.auto.tfvars` — catalogs and their `schemas`.
- `<infra-repo>/infrastructure/volumes.auto.tfvars` — existing volume entries.
- `accelerator/.env` — the workspace profile and host `deploy.sh` hands to the default provider.

### From upstream skills

- `create-catalog` — scaffolded `modules/catalog`, real catalog entries, and the confirmed
  workspace target.

## Prerequisites

- [ ] `check-prerequisites` and `check-cicd-prerequisites` pass (or passed earlier in this session).
- [ ] At least one catalog exists via `create-catalog`, so `modules/catalog` is scaffolded and the
      volume has a real `catalogs.auto.tfvars` entry to attach to.
- [ ] The workspace-targeting question `create-catalog` asks has been answered and still holds —
      volumes land in whichever workspace the default `databricks` provider targets, same as
      catalogs and grants. Do not re-ask if `create-catalog`/`manage-catalog-access` confirmed it
      earlier in this conversation and nothing changed; otherwise follow
      [default-provider-target.md](../../../docs/known-issues/default-provider-target.md).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather details and write the tfvars entry
- [ ] Step 2: Scaffold the module
- [ ] Step 3: Plan
- [ ] Step 4: Apply after review
- [ ] Step 5: Validate
```

Same standing pattern as the other skills in this group (reusable module + `for_each` + committed
`*.auto.tfvars`, no CI edits per instance). Volumes are workspace-scoped, like catalogs: plain
default `databricks` provider, ordinary workspace-level auth.

### Step 1: Gather details and write the tfvars entry

Collect and confirm the inputs. Write the entry into
`<infra-repo>/infrastructure/volumes.auto.tfvars` (create it if missing; no `.example` — the shape is
in `modules/volume/variables.tf`'s descriptions and the `volumes` variable in root
`variables.tf`). Committed, not gitignored: none of it is secret.

### Step 2: Scaffold the module

Run exactly:

```
bash ${CLAUDE_SKILL_DIR}/implement.sh
```

Idempotent: scaffolds `modules/volume/{versions,variables,main,outputs}.tf`, root `volumes.tf`
(the `for_each` module block), the `volumes` variable in `variables.tf`, and aggregated outputs in
`outputs.tf`. Never overwrites an existing file, so after the first volume it is a no-op (confirm
"Nothing to do"). Writes only generic definitions, never real values.

It errors out if `modules/catalog/main.tf` is missing (pointing to `create-catalog`): `volumes.tf`
references `module.catalog[...]` outputs for the parent `catalog_name` and the default EXTERNAL
`storage_location`.

### Step 3: Plan

Default — **A. Through the CI/CD pipeline.** Commit what Step 2 scaffolded (first volume only) plus
the `volumes.auto.tfvars` edit, branch, push, open a PR (`open-terraform-pr`).
`terraform-plan.yml` posts the plan. No repo-variable or workflow change.

Escape hatch — **B. Locally**, for a fast plan-review loop:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh plan
```

It checks ordinary workspace-level auth (not account-level — volumes are workspace-scoped), then
runs `terraform init` + `plan -out=tfplan`.

Show the plan to the user, with destroys called out. If plan fails (e.g. the name validation),
fix the entry and re-plan.

### Step 4: Apply after review

Get explicit confirmation — this creates real Unity Catalog volumes. Never auto-apply.

- **A.** Merge the PR; `terraform-apply.yml` applies.
- **B.** Only if the user explicitly overrides the repo's never-apply-locally rule:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh apply
```

It applies exactly the reviewed `tfplan` and prints outputs.

### Step 5: Validate

Read back state (see Verification). If the apply failed (e.g. an EXTERNAL path not covered by a
registered credential), fix the entry and return to Step 3.

**Adding volume #2 and beyond:** Step 1 again, a new entry in the existing `volumes.auto.tfvars`,
Step 2 reports "Nothing to do", then Steps 3–5. No `.github/workflows/*.yml` edit and no
`gh variable set`, for any number of volumes.

## Outputs

### Files changed

- `<infra-repo>/infrastructure/volumes.auto.tfvars` — new entry; committed.
- First run only: `modules/volume/*.tf`, `volumes.tf`, `variables.tf`, `outputs.tf`; committed.
- `<infra-repo>/infrastructure/tfplan` — local plan file (option B); deleted after apply.

### Report to the user

- PR link (option A) or plan summary, with destroys on their own line.
- After apply: `volume_full_names` and `volume_storage_locations` (maps keyed by volume slug).
- That nobody but workspace admins can read/write the volume until volume grants exist.

## Verification

- `terraform output volume_full_names` and `terraform output volume_storage_locations` show the
  new slug, with the expected `catalog.schema.volume` name and storage path.

## Rules

### Always

- Terraform reaches real infra only through a PR and CI; show the plan and get explicit approval.
- Apply only from a reviewed plan (`deploy.sh apply` hard-refuses without a saved `tfplan`).
- Confirm catalog, schema, and MANAGED vs. EXTERNAL with the user.
- Confirm the workspace target, as `create-catalog` does.
- Follow `<infra-repo>/docs/naming-conventions.md`; require a compliant name for every volume, not
  just prod.
- Keep one resource type per PR; use generic example names (`sales`, `finance`, `analytics`).
- Add a volume as a committed `volumes.auto.tfvars` entry only.

### Never

- Never apply locally (`deploy.sh apply`) unless the user explicitly overrides the repo rule in
  those words; never auto-apply; never `terraform destroy` unless asked in those words.
- Never create the owning catalog or schema; say so instead.
- Never grant read/write privileges on the volume.
- Never invent an EXTERNAL `storage_location` outside a registered external location's credential.
- Never guess which workspace volumes land in.
- Never accept a non-compliant volume name and proceed — the `validation` block rejects it at plan
  anyway.
- Never let `implement.sh` overwrite files or write real per-volume values.

## Known issues

- **Does not grant volume access.** Only workspace admins can use a new volume. Volume grants
  (`READ VOLUME`, `WRITE VOLUME`) via `databricks_grants` are a distinct securable type:
  `manage-catalog-access`'s `catalog_access.tf` only sets `catalog` or `schema`, never `volume`.
  Extending it (or this skill) is not built — say so plainly.
- **Silent wrong-workspace target** — see
  [default-provider-target.md](../../../docs/known-issues/default-provider-target.md).

## References

- `${CLAUDE_SKILL_DIR}/implement.sh` — execute: scaffolds `modules/volume` and `volumes.tf`.
- `${CLAUDE_SKILL_DIR}/templates/` — read: the Terraform `implement.sh` copies in (`infrastructure/` mirrors
  the target paths; `append/` holds blocks added to root `variables.tf`/`outputs.tf`). Change the
  Terraform here, never inline in the script; `scripts/check_template_drift.py` compares it with
  the live repo.
- `${CLAUDE_SKILL_DIR}/deploy.sh` — execute: `plan` (workspace auth, saved plan) and `apply` (reviewed plan only).
- [`docs/known-issues/default-provider-target.md`](../../../docs/known-issues/default-provider-target.md) — read: workspace targeting.
- `<infra-repo>/docs/naming-conventions.md` — read: volume naming pattern (sibling repo).
