---
name: manage-catalog-access
description: Creates account-level Databricks groups with members and grants them privileges on Unity Catalog catalogs or schemas, through Terraform with a reviewed plan before any apply. Use when the user asks to create a group, add users to a group, or grant catalog or schema access to a group. Not for creating catalogs or schemas (use create-catalog).
metadata:
  layer: platform
  kind: capability
  risk: writes-infra
  requires: [check-prerequisites, check-cicd-prerequisites, create-workspace, create-catalog]
---

# Manage catalog access

## Goal

Create account-level Databricks groups with members, and grant those groups privileges (e.g.
`USE_CATALOG`, `USE_SCHEMA`, `SELECT`, `MODIFY`, `CREATE_TABLE`) on a whole catalog or on one
schema within it. It does **not** create catalogs/schemas, create account users, or grant
workspace login access.

## When to use

### Use when

- The user asks to create a group, add users to a group, or grant catalog/schema access to a
  group.
- Another group, member, or grant is needed — one more entry in the committed tfvars files.

### Do not use when

- The catalog or schema does not exist yet — use `create-catalog`.
- The user needs volume privileges (`READ VOLUME`/`WRITE VOLUME`) — not built; see Known issues
  and `create-volume`.
- The user needs workspace login/UI access for a group — not built; see Known issues.
- The user asks for a service-principal-membership (`sp`) or attribute/tag-based (`abac`) group —
  only `acl`-type groups are built; say so.

## Inputs

### From the user

Ask before touching any file. Groups and grants can be gathered together, or a group now and
grants later (or the reverse, if the group exists).

**For each group:**

- **Environment** — sets the entry's `environment` field (`dev` | `stg` | `prod`); decides whether
  the name is pattern-enforced. Default `dev`.
- **Group slug** — for `environment = "dev"` (or `stg`) any name works (e.g. `data-engineers`).
  For `environment = "prod"` it must match the group pattern
  `acl_<env>_<domain>[_<subdomain>]_<role>` (e.g. `acl_prod_analytics_reader`,
  `acl_prod_sales_events_writer`) from `docs/naming-conventions.md`, enforced by a
  Terraform `validation` block on `var.groups` at `terraform plan`. The leading `acl_` is a
  reserved vocabulary slot (alongside `sp`/`abac`, reserved for not-yet-built capabilities)
  marking an object-level-grant group, not "any Databricks group". Never silently rename; show the
  pattern and ask for a compliant name.
- **Member emails** (`member_emails`) — existing Databricks account users only. Confirm each is a
  real account user; a typo fails at apply with a "user not found" error from the
  `databricks_user` data source. Default: empty list.
- **Member service principals** (`member_service_principals`) — application IDs of existing
  account service principals, e.g. a datasets repo's CI identity that must write the domain's
  tables (`deploy-data-contract`). Looked up, never created. Default: empty list.

**For each grant:**

- **Group** — must already have an entry in `groups.auto.tfvars`.
- **Catalog** — must already have an entry in `catalogs.auto.tfvars` (via `create-catalog`).
- **Catalog-level or schema-level** — if schema-level, which schema (must be in that catalog's
  `schemas` list). One entry targets exactly one catalog or one schema.
- **Privileges** — common: `USE_CATALOG`/`USE_SCHEMA` (required to see/traverse into it),
  `SELECT`, `MODIFY`, `CREATE_TABLE`, `CREATE_SCHEMA` (catalog-level only). No default: ask what
  access the group actually needs; over-granting is a real security decision.

**For each service principal that needs workspace entitlements** (e.g. a deploying CI identity):

- **Application ID** — the map key in `entitlements.auto.tfvars`. The principal must already be
  assigned to the workspace (`user_service_principals` / `admin_service_principals`).
- **Entitlements** — `workspace_access` (default `true`); `databricks_sql_access` only when asked.

### From the repo

- `<infra-repo>/infrastructure/account.auto.tfvars` — `databricks_account_id`, reused.
- `<infra-repo>/infrastructure/catalogs.auto.tfvars` — catalogs and their `schemas`.
- `<infra-repo>/infrastructure/groups.auto.tfvars`, `catalog_access.auto.tfvars` — existing entries.
- `accelerator/.env` — the workspace and account profiles `deploy.sh` hands to Terraform.

### From upstream skills

- `create-workspace` — `account.auto.tfvars`.
- `create-catalog` — scaffolded `modules/catalog` and real `catalogs.auto.tfvars` entries; its
  confirmed workspace target.

## Prerequisites

- [ ] `check-prerequisites` and `check-cicd-prerequisites` pass (or passed earlier in this session).
- [ ] `account.auto.tfvars` exists (from `create-workspace`'s gather step).
- [ ] At least one catalog exists via `create-catalog`, so `modules/catalog` is scaffolded and a
      grant has a real `catalogs.auto.tfvars` entry to point at.
- [ ] The workspace-targeting question `create-catalog` asks has been answered and still holds —
      grants land in whichever workspace the default `databricks` provider targets. Do not re-ask
      if it was confirmed earlier in this conversation and nothing changed; otherwise follow
      [default-provider-target.md](../../../docs/known-issues/default-provider-target.md).
- [ ] An account admin is available for the account-level login (group creation is account-level).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather details and write the tfvars entries
- [ ] Step 2: Scaffold the module and grants
- [ ] Step 3: Plan
- [ ] Step 4: Apply after review
- [ ] Step 5: Validate
```

Same standing pattern (reusable module + `for_each` + committed `*.auto.tfvars`, no CI edits per
instance), with **two provider scopes in one skill**:

- **Groups are account-scoped.** `databricks_group` and `databricks_group_member` use the
  `databricks.mws` aliased provider (same as `create-workspace`'s workspace/admin-assignment
  resources): group membership is account-level, shared across every workspace in the account.
- **Grants are workspace-scoped.** `databricks_grants` uses the plain default `databricks`
  provider, so it acts on whichever one workspace that provider targets — the same gotcha as
  `create-catalog`.

### Step 1: Gather details and write the tfvars entries

Collect and confirm the inputs. Write/update entries in
`<infra-repo>/infrastructure/groups.auto.tfvars` and
`<infra-repo>/infrastructure/catalog_access.auto.tfvars` (create either if missing; no `.example` —
the shape is in `modules/group/variables.tf` and root `variables.tf`'s `catalog_grants`
description). A group needing both catalog-level and schema-level privileges gets two separate
`catalog_grants` entries, because `databricks_grants` takes exactly one securable argument. Both
files are committed, not gitignored: privilege names and member emails are not credentials.

### Step 2: Scaffold the module and grants

Run exactly:

```
bash ${CLAUDE_SKILL_DIR}/implement.sh
```

Idempotent: scaffolds `modules/group/{versions,variables,main,outputs}.tf`, root `groups.tf` (the
group `for_each` module block), root `catalog_access.tf` (the `databricks_grants` `for_each`
resources), the `groups`/`catalog_grants` variables in `variables.tf`, and a `group_names` output
in `outputs.tf`. Never overwrites an existing file, so after the first run it is a no-op (confirm
"Nothing to do"). Writes only generic definitions, never real values.

It errors out if `modules/catalog/main.tf` is missing (pointing to `create-catalog`):
`catalog_access.tf`'s grants reference `module.catalog[...]` outputs directly.

### Step 3: Plan

Default — **A. Through the CI/CD pipeline.** Commit what Step 2 scaffolded (first run only) plus
the `groups.auto.tfvars`/`catalog_access.auto.tfvars` edits, branch, push, open a PR
(`open-terraform-pr`). `terraform-plan.yml` posts the plan. No repo-variable or workflow change.

Escape hatch — **B. Locally**, for a fast plan-review loop:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh plan
```

It checks **both** auth scopes: account-level (if not logged in, runs
`databricks auth login --host https://accounts.cloud.databricks.com ...` — an ACCOUNT ADMIN must
do this) **and** ordinary workspace-level (`manage-auth`), then runs `terraform init` +
`plan -out=tfplan`.

Show the plan to the user, with destroys called out. If plan fails, fix the entries and re-plan.

### Step 4: Apply after review

Get explicit confirmation — these are real access changes (no billed AWS resources). Never
auto-apply.

- **A.** Merge the PR; `terraform-apply.yml` applies.
- **B.** Only if the user explicitly overrides the repo's never-apply-locally rule:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh apply
```

It applies exactly the reviewed `tfplan`, then prints `group_names` and every other output.

### Step 5: Validate

Read back state (see Verification). If the apply failed (e.g. "user not found"), fix the entry
and return to Step 3. Tell the user plainly if members still lack workspace access.

**Adding group/grant #2 and beyond:** Step 1 again, new entries in the existing
`groups.auto.tfvars` and/or `catalog_access.auto.tfvars`, Step 2 reports "Nothing to do", then
Steps 3–5. No `.github/workflows/*.yml` edit and no `gh variable set`, for any number of groups or
grants.

## Outputs

### Files changed

- `<infra-repo>/infrastructure/groups.auto.tfvars` — group entries; committed.
- `<infra-repo>/infrastructure/catalog_access.auto.tfvars` — grant entries; committed.
- `<infra-repo>/infrastructure/entitlements.auto.tfvars` — service principal entitlements;
  committed.
- First run only: `modules/group/*.tf`, `groups.tf`, `catalog_access.tf`, `variables.tf`,
  `outputs.tf`; committed.
- `<infra-repo>/infrastructure/tfplan` — local plan file (option B); deleted after apply.

### Report to the user

- PR link (option A) or plan summary, with destroys on their own line.
- After apply: `group_names` (map keyed by group slug) and the grants applied.
- Whether members already have workspace access; if not, that it is a separate, unbuilt step.

## Verification

- `terraform output group_names` shows the new group slug.
- `terraform state list` includes the `databricks_grants` resource for each new
  `catalog_grants` entry.

## Rules

### Always

- Terraform reaches real infra only through a PR and CI; show the plan and get explicit approval.
- Apply only from a reviewed plan (`deploy.sh apply` hard-refuses without a saved `tfplan`).
- Ask explicitly which privileges a group needs.
- Confirm the workspace target, as `create-catalog` does.
- Follow `docs/naming-conventions.md`; for a `prod` group, require a compliant name.
- Keep one resource type per PR; use generic example names (`sales`, `finance`, `analytics`).
- Add groups and grants as committed `*.auto.tfvars` entries only.

### Never

- Never apply locally (`deploy.sh apply`) unless the user explicitly overrides the repo rule in
  those words; never auto-apply; never `terraform destroy` unless asked in those words.
- Never claim a catalog grant gives workspace login/UI access.
- Never create Databricks account users or service principals — `member_emails` and
  `member_service_principals` are only looked up via data sources.
- Never default to a broad privilege set (e.g. `ALL_PRIVILEGES`) "to be safe".
- Never guess which workspace grants land in.
- Never target both a catalog and a schema in one `catalog_grants` entry.
- Never accept a non-compliant `prod` group name and proceed — the `validation` block rejects it
  at plan anyway.
- Never repurpose the `sp`/`abac` prefixes as if implemented, or force such requests through
  `modules/group`.
- Never let `implement.sh` overwrite files or write real per-group/per-grant values.

## Known issues

- **Does not grant workspace access.** Catalog/schema privileges do not let anyone log into or
  see the workspace (browser, SQL Editor, notebooks); that needs a separate workspace assignment.
  `create-workspace`'s `admin_emails` only assigns individual users at `ADMIN`, not groups at
  `USER`. A group-based, non-admin assignment (extending `modules/workspace`'s `admin_emails`
  idea) is not built — flag it rather than working around it.
- **Silent wrong-workspace target** for grants — see
  [default-provider-target.md](../../../docs/known-issues/default-provider-target.md).
- **Account-level login fails** — most likely the user is not an account admin.

## References

- `${CLAUDE_SKILL_DIR}/implement.sh` — execute: scaffolds `modules/group`, `groups.tf`, `catalog_access.tf`.
- `${CLAUDE_SKILL_DIR}/templates/` — read: the Terraform `implement.sh` copies in (`infrastructure/` mirrors
  the target paths; `append/` holds blocks added to root `variables.tf`/`outputs.tf`). Change the
  Terraform here, never inline in the script; `scripts/check_template_drift.py` compares it with
  the live repo.
- `${CLAUDE_SKILL_DIR}/deploy.sh` — execute: `plan` (account + workspace auth, saved plan) and `apply` (reviewed plan only).
- [`docs/known-issues/default-provider-target.md`](../../../docs/known-issues/default-provider-target.md) — read: workspace targeting.
- `docs/naming-conventions.md` — read: group naming pattern and type vocabulary (sibling repo).
