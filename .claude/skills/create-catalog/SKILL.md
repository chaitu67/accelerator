---
name: create-catalog
description: Creates Unity Catalog catalogs with schemas, each backed by its own external S3 storage, through Terraform with a reviewed plan before any apply. Use when the user asks to create a catalog, schema, or external storage location, including a second or later catalog. Not for volumes (use create-volume) or group access (use manage-catalog-access).
metadata:
  layer: platform
  kind: capability
  risk: writes-infra
  requires: [check-prerequisites, check-cicd-prerequisites, create-workspace]
---

# Create a Unity Catalog catalog

## Goal

Create catalogs (each with its own dedicated S3 bucket, IAM role, storage credential, and external
location) and their schemas in the infra repo's Terraform project. It does **not**
create or assign a Unity Catalog metastore, create volumes, or grant access.

## When to use

### Use when

- The user asks to create a Unity Catalog catalog, schema, or external storage location via
  Terraform.
- Another catalog is needed, or schemas are added to an existing catalog's entry.

### Do not use when

- The user wants a volume — use `create-volume`.
- The user wants groups or grants on a catalog — use `manage-catalog-access`.
- No workspace exists yet — use `create-workspace`.
- The account has no metastore — a distinct, one-time account-level setup this skill does not
  cover.

## Inputs

### From the user

Ask before touching any file; never guess.

- **Target workspace** — catalogs land in whatever workspace the default provider targets (see
  Step 1). List the slugs in `<infra-repo>/infrastructure/workspaces.auto.tfvars`; use
  `AskUserQuestion` if more than one, confirm if exactly one. No default.
- **Environment** — sets the entry's `environment` field (`dev` | `stg` | `prod`); decides whether
  the name is pattern-enforced. Default `dev`.
- **Catalog slug/name** — the map key. For `environment = "dev"` (or `stg`) any name works (e.g.
  `analytics`). For `environment = "prod"` it must match the catalog pattern
  `<env>_<domain>[_<subdomain>]` (e.g. `prod_analytics`, `prod_sales_events`) from
  `docs/naming-conventions.md`, enforced by a Terraform `validation` block on
  `var.catalogs` at `terraform plan`. Never silently rename; show the pattern and ask for a
  compliant name.
- **Comment** (optional) — the catalog's purpose.
- **Root S3 bucket name** (`bucket_name`) — must be globally unique across all of S3. Default
  `<catalog-slug>-uc-storage-<random-suffix>`; confirm.
- **Storage credential / IAM role name** (`storage_credential_role_name`) — default
  `databricks-uc-<catalog-slug>-storage`; confirm.
- **Schema names** (`schemas`) — a list; may be empty and extended later in the same entry.
- **Landing zone** (`landing`) — default `false`. `true` also registers `s3://<bucket>/landing` as
  the `<catalog>-landing` external location for standard datasets; set it through
  `setup-landing-zone` rather than by hand.
- **`bucket_force_destroy`** — default `false`; `true` only if the user explicitly wants easy
  teardown of a disposable/test catalog.
- **AWS identity confirmation** — run `aws sts get-caller-identity`; the new IAM role/bucket land
  in whichever AWS account it resolves to.

### From the repo

- `<infra-repo>/infrastructure/workspaces.auto.tfvars` — workspace slugs to choose from.
- `<infra-repo>/infrastructure/account.auto.tfvars` — `databricks_account_id`, reused (from
  `create-workspace`), not re-gathered.
- `accelerator/.env` — `DATABRICKS_WORKSPACE_HOST`/`DATABRICKS_WORKSPACE_PROFILE`, handed to the
  default provider by `deploy.sh` (via `scripts/lib/auth.sh`).
- `<infra-repo>/infrastructure/catalogs.auto.tfvars` — existing catalog entries.

### From upstream skills

- `create-workspace` — `account.auto.tfvars` and at least one `RUNNING` workspace; its
  `workspace_urls` output.

## Prerequisites

- [ ] `check-prerequisites` and `check-cicd-prerequisites` pass (or passed earlier in this
      session). This group runs after the CI/CD foundation so state is in the S3 backend from the
      first apply.
- [ ] `account.auto.tfvars` exists (from `create-workspace`'s gather step).
- [ ] At least one workspace exists and is `RUNNING` (`create-workspace` or otherwise). Which one
      is asked in Step 1, not assumed.
- [ ] A metastore exists and is assigned to the target workspace. Most accounts have one
      auto-provisioned and auto-assigned per region; confirm with
      `databricks account metastores list --profile ACCOUNT` and `databricks metastores current`.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Confirm the target workspace
- [ ] Step 2: Gather details and write the tfvars entry
- [ ] Step 3: Scaffold the module
- [ ] Step 4: Plan
- [ ] Step 5: Apply after review
- [ ] Step 6: Validate
```

Same standing pattern as `create-workspace` (reusable module + `for_each` + committed
`*.auto.tfvars`, no CI edits per instance), but **workspace-scoped, not account-scoped**.
`create-workspace`'s resources use the `databricks.mws` aliased provider (operations against
`accounts.cloud.databricks.com`). Catalogs, schemas, storage credentials, and external locations
use the plain **default** `databricks` provider in `providers.tf` (configured locally by
`databricks_host`/`databricks_profile`, which `deploy.sh` sets from `.env`; in CI the workflows pass the `DATABRICKS_HOST`
repo variable as `TF_VAR_databricks_host`), because Unity Catalog's REST API operates against one workspace. So
`modules/catalog` needs no `configuration_aliases` in its `versions.tf`, and the root `catalogs.tf`
module call needs no `providers = {}` block.

### Step 1: Confirm the target workspace

This is a hard architectural constraint, not a formality: every catalog in this project shares
whatever one workspace the default provider targets; there is no per-catalog workspace selection.

1. Ask which workspace (see Inputs). Never treat it as answered just because the provider already
   targets *some* workspace.
2. Get its real URL: `terraform output workspace_urls` (once applied) or the Account Console.
3. Get the current provider target: locally `DATABRICKS_WORKSPACE_HOST` in `.env`
   (`bash .claude/skills/manage-auth/auth.sh status databricks`); in CI the `DATABRICKS_HOST`
   repo variable.
4. If they differ, stop and ask: repoint locally with `manage-auth` (`auth.sh set
   DATABRICKS_WORKSPACE_HOST …`, `set DATABRICKS_WORKSPACE_PROFILE …`, then `login databricks`)
   and `gh variable set DATABRICKS_HOST` for CI, or pick a workspace that already matches.

Catalogs in two different workspaces in the same state would need a manually added aliased
`databricks` provider per workspace, because provider blocks cannot be generated with `for_each`
(unlike `modules/workspace`, which needs one shared account-level provider). That is a design
change — say so rather than improvising. Details:
[default-provider-target.md](../../../docs/known-issues/default-provider-target.md).

### Step 2: Gather details and write the tfvars entry

Collect and confirm the remaining inputs. Write the entry into
`<infra-repo>/infrastructure/catalogs.auto.tfvars` (create it if missing; no `.example` — the shape
is in `modules/catalog/variables.tf`'s descriptions and the `catalogs` variable). Committed, not
gitignored: none of it is secret.

### Step 3: Scaffold the module

Run exactly:

```
bash ${CLAUDE_SKILL_DIR}/implement.sh
```

Idempotent: scaffolds `modules/catalog/{versions,variables,main,outputs}.tf`, root `catalogs.tf`
(the `for_each` module block), the `catalogs` variable in `variables.tf`, and aggregated outputs
in `outputs.tf`. Never overwrites an existing file, so after the first catalog it is a no-op
(confirm "Nothing to do"). Writes only generic definitions, never real values.

It errors out if `account.auto.tfvars` is missing (pointing to `create-workspace`):
`databricks_account_id` becomes the storage credential IAM role's `external_id`, the same idiom as
the cross-account role. It uses the `databricks_aws_unity_catalog_assume_role_policy` and
`databricks_aws_unity_catalog_policy` data sources (the Unity Catalog analogues of the
`databricks_aws_*` data sources in `modules/workspace`) instead of hand-maintained policy JSON.

### Step 4: Plan

Default — **A. Through the CI/CD pipeline.** Commit what Step 3 scaffolded (first catalog only)
plus the `catalogs.auto.tfvars` edit, branch, push, open a PR (`open-terraform-pr`).
`terraform-plan.yml` posts the plan. No repo-variable or workflow change.

Escape hatch — **B. Locally**, for a fast plan-review loop:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh plan
```

It checks ordinary workspace-level auth only (`manage-auth`; no account-admin OAuth
login, since nothing here is account-level), warns on any `bucket_name` in `catalogs.auto.tfvars`
already reachable in S3, then runs `terraform init` + `plan -out=tfplan`.

Show the plan to the user, with destroys called out. If plan fails (e.g. the prod name
validation), fix the entry and re-plan.

### Step 5: Apply after review

Get explicit confirmation — this creates real, billed AWS + Databricks infrastructure. Never
auto-apply.

- **A.** Merge the PR; `terraform-apply.yml` applies.
- **B.** Only if the user explicitly overrides the repo's never-apply-locally rule:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh apply
```

It applies exactly the reviewed `tfplan` and prints outputs.

### Step 6: Validate

Read back the outputs (see Verification). If the apply failed, see Known issues, fix, and return
to Step 4.

**Adding catalog #2 and beyond:** Steps 1–2 again, a new entry in the existing
`catalogs.auto.tfvars`, Step 3 reports "Nothing to do", then Steps 4–6. No
`.github/workflows/*.yml` edit and no `gh variable set`, for any number of catalogs.

## Outputs

### Files changed

- `<infra-repo>/infrastructure/catalogs.auto.tfvars` — new or extended entry; committed.
- First run only: `modules/catalog/*.tf`, `catalogs.tf`, `variables.tf`, `outputs.tf`; committed.
- `<infra-repo>/infrastructure/tfplan` — local plan file (option B); deleted after apply.

### Report to the user

- The confirmed target workspace and its URL.
- PR link (option A) or plan summary, with destroys on their own line.
- After apply: `catalog_names`, `catalog_external_location_urls`, `catalog_schema_full_names`
  (maps keyed by catalog slug).

## Verification

- `terraform output catalog_names`, `terraform output catalog_external_location_urls`, and
  `terraform output catalog_schema_full_names` show the new slug.
- `databricks catalogs list --profile <DATABRICKS_WORKSPACE_PROFILE from .env>` against the confirmed workspace lists
  the catalog.

## Rules

### Always

- Terraform reaches real infra only through a PR and CI; show the plan and get explicit approval.
- Apply only from a reviewed plan (`deploy.sh apply` hard-refuses without a saved `tfplan`).
- Confirm the target workspace against the default provider's actual current target before
  proceeding; confirm bucket name, catalog name, and the active AWS identity.
- Follow `docs/naming-conventions.md`; for a `prod` catalog, require a compliant name.
- Give each catalog its own bucket + IAM role + storage credential (matches `modules/workspace`'s
  self-containment). A shared credential/bucket across catalogs is a separate design.
- Keep one resource type per PR; use generic example names (`sales`, `finance`, `analytics`).
- Add a catalog as a committed `catalogs.auto.tfvars` entry only.

### Never

- Never apply locally (`deploy.sh apply`) unless the user explicitly overrides the repo rule in
  those words; never auto-apply; never `terraform destroy` unless asked in those words.
- Never create or assign a metastore; say so if the account lacks one.
- Never guess which workspace catalogs land in, or treat it as answered because the provider
  targets *some* workspace.
- Never accept a non-compliant `prod` name and proceed — the `validation` block rejects it at plan
  anyway.
- Never let `implement.sh` overwrite files or write real per-catalog values.
- Never set `bucket_force_destroy` to `true` without an explicit request.
- Never edit `.github/workflows/*.yml` or run `gh variable set` to add a catalog.

## Known issues

- **IAM propagation delay.** `databricks_storage_credential` can fail on apply with a
  credential-validation error although the role/policy were just created.
  `modules/catalog/main.tf` has a `time_sleep.iam_propagation` (30s) that the storage credential
  depends on. If it still fails, re-run `deploy.sh plan` then `deploy.sh apply` (or the pipeline);
  nothing needs recreating. See [iam-propagation.md](../../../docs/known-issues/iam-propagation.md).
- **Silent wrong-workspace target.** If `providers.tf`'s default connection points at a different
  workspace than intended, catalogs are created there silently. See Step 1 and
  [default-provider-target.md](../../../docs/known-issues/default-provider-target.md).
- **Bucket name collision.** Apply fails with `BucketAlreadyExists` if `bucket_name` is taken
  anywhere in S3; pick a different name.

## References

- `${CLAUDE_SKILL_DIR}/implement.sh` — execute: scaffolds `modules/catalog` and wiring.
- `${CLAUDE_SKILL_DIR}/templates/` — read: the Terraform `implement.sh` copies in (`infrastructure/` mirrors
  the target paths; `append/` holds blocks added to root `variables.tf`/`outputs.tf`). Change the
  Terraform here, never inline in the script; `scripts/check_template_drift.py` compares it with
  the live repo.
- `${CLAUDE_SKILL_DIR}/deploy.sh` — execute: `plan` (workspace auth, bucket check, saved plan) and `apply` (reviewed plan only).
- [`docs/known-issues/default-provider-target.md`](../../../docs/known-issues/default-provider-target.md) — read: workspace targeting.
- [`docs/known-issues/iam-propagation.md`](../../../docs/known-issues/iam-propagation.md) — read: IAM propagation.
- `docs/naming-conventions.md` — read: catalog naming pattern (sibling repo).
