---
name: create-workspace
description: Provisions a Databricks-on-AWS workspace with a Databricks-managed VPC through Terraform, with a reviewed plan before any apply. Use when the user asks to create, provision, or stand up a new Databricks workspace, including a second or later one. Not for catalogs or schemas inside a workspace (use create-catalog).
metadata:
  layer: platform
  kind: capability
  risk: writes-infra
  requires: [check-prerequisites, check-cicd-prerequisites]
---

# Create a Databricks workspace

## Goal

Create a new Databricks workspace on AWS with a Databricks-managed VPC (Databricks creates and
manages the VPC itself; no pre-existing VPC/subnets required), in the infra repo's
`infrastructure/` Terraform project, against the S3-backed remote state. Customer-managed VPC is
out of scope, and so are Unity Catalog objects inside the workspace.

## When to use

### Use when

- The user asks to create, provision, or stand up a Databricks workspace via Terraform.
- A second (or Nth) workspace is needed: it is one more entry in the committed
  `workspaces.auto.tfvars`, never a CI workflow or GitHub repo variable change.

### Do not use when

- The user wants a catalog, schema, or external storage location — use `create-catalog`.
- The user wants groups or grants — use `manage-catalog-access`.
- The user wants a serverless-only workspace (nothing created in their AWS account) — use
  `create-serverless-workspace`.
- The user needs a customer-managed VPC (bring-your-own VPC/subnets/security groups) — not
  implemented; see Rules.
- The CI/CD foundation is not in place yet — run `check-cicd-prerequisites` first.

## Inputs

### From the user

Ask before touching any file; never guess or silently default anything with real consequences
(money, naming, which AWS account). Use `AskUserQuestion` for the ones with real tradeoffs.

- **Workspace display name** — the workspace's visible name.
- **Map key/slug** (e.g. `workshop-workspace`) — the `workspaces` map key; keys the
  `workspace_urls` output and defaults `deployment_name`/`cross_account_role_name` when not set.
- **Deployment name** — prefixes the account-level resource names (credentials/storage config),
  not the URL (see Known issues). Default: derived from the display name; confirm. The workspace
  URL is auto-assigned by Databricks and only known after apply.
- **AWS region** — default: the existing `aws_region` in `terraform.tfvars`.
- **Root S3 bucket name** — must be globally unique across all of S3, not just this AWS account.
  Default: `<deployment-name>-dbfs-root-<random-suffix>`; confirm.
- **Cross-account IAM role name** — default `databricks-<deployment-name>-crossaccount`, unless the
  user wants to reuse an existing cross-account role from a prior workspace in the same AWS
  account (credentials/storage configs can be shared across workspaces).
- **Pricing tier** — STANDARD / PREMIUM / ENTERPRISE. Default PREMIUM (needed for most governance
  features), but ask rather than assume.
- **Databricks account ID** — from the Account Console (top right), or `DATABRICKS_ACCOUNT_ID`
  in `accelerator/.env` (`manage-auth/auth.sh status databricks`) if it is already set.
  Always confirm explicitly even when discoverable: a workspace under the wrong account is a real,
  costly mistake. Needed once; every workspace in the map shares the same account.
- **AWS identity confirmation** — run `aws sts get-caller-identity` and show the account, so the
  IAM role and S3 bucket land in the same account `configure-github-oidc` already confirmed and
  scoped CI's role to.
- **Local account login** — `DATABRICKS_ACCOUNT_ID` and `DATABRICKS_ACCOUNT_PROFILE` (default
  `ACCOUNT`) in `accelerator/.env`, set and logged in through `manage-auth`. `deploy.sh` refuses
  to run if `.env`'s account ID differs from `account.auto.tfvars`.
- **`root_bucket_force_destroy`** — default `false` (AWS's safe default); `true` only if the user
  explicitly wants easy teardown of a disposable workspace.
- **Workspace admins (`admin_emails`)** — account user emails to get ADMIN on this workspace.
  Account-admin status alone does not grant workspace access; without at least one entry, nobody
  can log in to the new workspace until someone assigns access by hand. Default: the user's own
  account email, confirmed. Each email must already be a user in the Databricks account.

### From the repo

- `<infra-repo>/infrastructure/terraform.tfvars` (gitignored, optional) — existing `aws_region`.
- `accelerator/.env` — the account and workspace profiles `deploy.sh` hands to Terraform.
- `<infra-repo>/infrastructure/workspaces.auto.tfvars` (committed) — existing workspace entries.
- `<infra-repo>/infrastructure/account.auto.tfvars` (committed) — `databricks_account_id`, if set.
- `<infra-repo>/infrastructure/backend.tf` — must already point at the S3 backend.

### From upstream skills

- `check-prerequisites` and `check-cicd-prerequisites` — base Terraform environment, remote
  backend, OIDC role, CI pipeline confirmed.
- `configure-github-oidc` — the AWS account CI's role is scoped to.

## Prerequisites

- [ ] `check-prerequisites`'s `check.sh` passes (or passed earlier in this session).
- [ ] `check-cicd-prerequisites`'s `check.sh` passes. Platform skills
      run after both `scaffold-infrastructure` and the CI/CD foundation
      (`create-cicd-workflows` and its prerequisites), not right after scaffolding, so the first real
      `terraform apply` already writes to the S3 backend; there is no local-state deployment to
      migrate later. If it still reports the backend as
      local, run `setup-remote-backend` first.
- [ ] Account-level Databricks auth is possible: the user is an account admin. Neither check
      above covers this; it is specific to workspace creation. `deploy.sh` triggers the login.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather details and write the tfvars entry
- [ ] Step 2: Scaffold the module
- [ ] Step 3: Plan
- [ ] Step 4: Apply after review
- [ ] Step 5: Validate
```

Steps run in this order, never skipped or reordered.

**The pattern.** Workspace resources live in one reusable `modules/workspace` module, instantiated
via `for_each` over a `workspaces` map variable (root `variables.tf` and `workspaces.tf`). Values
live in a committed, non-secret `workspaces.auto.tfvars` (Terraform auto-loads `*.auto.tfvars`
files locally and in CI) — no `TF_VAR_*`, no `gh variable set`, no workflow YAML edit. This replaced an earlier
per-workspace-variable pattern that caused two real CI failures (history in
`create-cicd-workflows`'s SKILL.md, `create-cicd-workflows`).

### Step 1: Gather details and write the tfvars entry

Collect and confirm every input above. Then add a new entry to the `workspaces` map in
`<infra-repo>/infrastructure/workspaces.auto.tfvars` (create the file if missing; there is no
`.example` — the shape is in `variables.tf` and the file's own comments once created). Fields:
`display_name`, `deployment_name`, `aws_region`, `root_bucket`, `root_bucket_force_destroy`,
`cross_account_role_name`, `pricing_tier`, `admin_emails`. The file is committed, not gitignored: names, regions,
bucket names and tiers already appear in every `terraform plan`/PR comment.

First time only, write `databricks_account_id` into `<infra-repo>/infrastructure/account.auto.tfvars`
(committed). Local auth (profiles) lives in `accelerator/.env`, not in any tfvars file; CI does not
need it.

### Step 2: Scaffold the module

Run exactly:

```
bash ${CLAUDE_SKILL_DIR}/implement.sh
```

Idempotent. Inside `<infra-repo>/infrastructure/` it scaffolds `mws_provider.tf` (account-level
provider + its 2 variables), `modules/workspace/{versions,variables,main,outputs}.tf`, root
`workspaces.tf` (the `for_each` module block), the `workspaces` variable in `variables.tf`, and
aggregated outputs in `outputs.tf`. It never overwrites an existing file (matching
`scaffold-infrastructure`'s convention), so after the first
workspace it is a no-op (confirm it reports "Nothing to do"). It writes only generic definitions,
never the values from Step 1.

The module uses the `databricks` provider's `databricks_aws_assume_role_policy`,
`databricks_aws_crossaccount_policy`, and `databricks_aws_bucket_policy` data sources to generate
the IAM/S3 policies, rather than hand-maintained policy JSON that goes stale.

### Step 3: Plan

Default — **A. Through the CI/CD pipeline.** Commit what Step 2 scaffolded (first workspace only)
plus the Step 1 edits to `workspaces.auto.tfvars` (and `account.auto.tfvars`, first time only),
then branch, push, and open a PR (`open-terraform-pr` does this). `terraform-plan.yml` posts the
plan as a PR comment. No repo-variable or workflow change is needed: Terraform auto-loads the
committed `.auto.tfvars` files.

Escape hatch — **B. Locally**, for a fast plan-review loop or if the pipeline is not wired the
way the user wants (state is the same S3 backend either way):

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh plan
```

- Loads `accelerator/.env` and runs `manage-auth` `check aws databricks`; if not authenticated,
  `login` opens the browser (`databricks auth login --host https://accounts.cloud.databricks.com
  --account-id <id> --profile <DATABRICKS_ACCOUNT_PROFILE>`), safe to run directly. It must be
  done by an account admin, not a workspace user/admin; that is the most likely reason it fails.
  Then hands the `.env` profiles to `terraform plan` as `-var` flags.
- Warns (does not block) if any `root_bucket` in `workspaces.auto.tfvars` already exists and is
  reachable — S3 names are global, so a collision needs a different name.
- Runs `terraform init` and `terraform plan -out=tfplan`, saving
  `<infra-repo>/infrastructure/tfplan`. `backend.tf` already points at the S3 backend (from
  `setup-remote-backend`), so this uses the same shared state as the pipeline.

Either way, show the plan to the user, with any destroys called out. If plan fails, fix the input
or config and re-plan.

### Step 4: Apply after review

Get explicit confirmation first — this creates real, billed AWS and Databricks infrastructure
(an S3 bucket, an IAM role, a workspace; EC2 capacity once clusters run). Never auto-apply.

- **A.** Merge the PR to `main`; `terraform-apply.yml` pauses for approval if the `production`
  GitHub Environment has required reviewers, then applies.
- **B.** Only if the user explicitly overrides the repo's never-apply-locally rule:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh apply
```

It applies exactly the reviewed `tfplan` (refuses if none is saved), then prints outputs. On
failure, created resources stay in state; re-run `deploy.sh plan`, review, apply again.

### Step 5: Validate

Workspace creation takes several minutes after apply succeeds. Check `workspace_statuses` (or the
Account Console) until the new slug reads `RUNNING`. If it fails, see Known issues, fix, and
return to Step 3.

**Adding workspace #2 and beyond:** Step 1 for the new workspace, a new entry in the existing
`workspaces.auto.tfvars`, Step 2 reports "Nothing to do", then Steps 3–5. No
`.github/workflows/*.yml` edit and no `gh variable set`, ever, for any number of workspaces. A
genuinely new kind of input (e.g. customer-managed VPC) is a module change (variable + resource in
`modules/workspace`), not a CI change — CI forwards nothing per workspace.

## Outputs

### Files changed

- `<infra-repo>/infrastructure/workspaces.auto.tfvars` — new map entry; committed.
- `<infra-repo>/infrastructure/account.auto.tfvars` — `databricks_account_id`, first time; committed.
- First run only: `mws_provider.tf`, `modules/workspace/*.tf`, `workspaces.tf`, `variables.tf`,
  `outputs.tf`; committed.
- `<infra-repo>/infrastructure/tfplan` — local plan file (option B); deleted after apply.

### Report to the user

- PR link (option A) or the plan summary, with destroys on their own line.
- After apply: `workspace_urls` and `workspace_statuses` (maps keyed by workspace slug).
- Whether the workspace has reached `RUNNING`.

## Verification

- `terraform output workspace_urls` and `terraform output workspace_statuses` in
  `<infra-repo>/infrastructure/` show the new slug, with status `RUNNING`.
- The workspace appears in the Account Console under the confirmed account.

## Rules

### Always

- Terraform reaches real infra only through a PR and CI; show the plan and get explicit
  approval before any apply.
- Apply only from a reviewed plan (`deploy.sh apply` hard-refuses without a saved `tfplan`; `terraform-apply.yml` runs only after
  `terraform-plan.yml`'s PR comment is reviewed and merged).
- Confirm the Databricks account ID, workspace naming, and active AWS identity with the user.
- Follow `<infra-repo>/docs/naming-conventions.md` for names.
- Keep one resource type per PR; use generic example names (`sales`, `finance`, `analytics`).
- Add a workspace as a committed `workspaces.auto.tfvars` entry only.
- When refactoring an existing, already-applied single-workspace `workspace.tf` into this module,
  land the module, the `moved` blocks, and the matching `workspaces.auto.tfvars` entry in the
  **same** plan/apply, and verify locally that `terraform plan` shows
  `0 to add, 0 to change, 0 to destroy` (all resources moved) before pushing. Splitting them
  makes Terraform plan to destroy the live infrastructure.

### Never

- Never run before `check-cicd-prerequisites` passes — that defeats clean, S3-managed state from
  the first real apply.
- Never apply locally (`deploy.sh apply`) unless the user explicitly overrides the repo rule in
  those words.
- Never auto-apply, and never `terraform destroy` unless the request says so in those words.
- Never guess account IDs, regions, or which AWS/Databricks identity is active.
- Never improvise a partial customer-managed VPC (`aws_vpc`, subnets, NAT gateway,
  `databricks_mws_networks`); say it is not implemented.
- Never let `implement.sh` overwrite files or write real per-workspace values (they go only into
  the two committed `.auto.tfvars` files).
- Never set `root_bucket_force_destroy` to `true` without an explicit request — it lets
  `terraform destroy` delete a non-empty bucket's data.
- Never edit `.github/workflows/*.yml` or run `gh variable set` to add a workspace.

## Known issues

- **IAM propagation delay.** `databricks_mws_credentials` can fail on apply with
  `"Failed credential validation checks: please use a valid cross account IAM role..."` although
  the role/policy were just created. `modules/workspace/main.tf` has a `time_sleep.iam_propagation`
  (30s, depends on the role policy) that `databricks_mws_credentials` depends on. If it still
  fails, re-run `deploy.sh plan` then `deploy.sh apply` (or re-run the pipeline); nothing needs
  recreating. See [iam-propagation.md](../../../docs/known-issues/iam-propagation.md).
- **`deployment_name` usually is not usable for the URL.** `databricks_mws_workspaces` errors with
  `"Deployment name cannot be used until a deployment name prefix is defined"` on accounts without
  a deployment name prefix (set only by Databricks; most accounts lack one — URLs look like
  `dbc-<random>.cloud.databricks.com`). So `modules/workspace/main.tf` does **not** set
  `deployment_name` on `databricks_mws_workspaces`; the URL is auto-assigned and read from
  `workspace_urls`. The module's `deployment_name` variable only prefixes `credentials_name` and
  `storage_configuration_name`.
- **Benign deprecation warning.** Plan/apply warn that `account_id` on `databricks_mws_*` resources
  "should be set as part of the Databricks Config, not in the resource." Ignore it: in the provider
  version pinned by `versions.tf`, `databricks_mws_storage_configurations` and
  `databricks_mws_workspaces` still error with "Missing required argument" without it (tested both
  ways). The module keeps `account_id = var.databricks_account_id` deliberately.
- **Bucket name collision.** Apply fails with `BucketAlreadyExists` if the root bucket name is
  taken anywhere in S3; pick a different `root_bucket`.

## References

- `${CLAUDE_SKILL_DIR}/implement.sh` — execute: scaffolds the account provider, `modules/workspace`, and wiring.
- `${CLAUDE_SKILL_DIR}/templates/` — read: the Terraform `implement.sh` copies in (`infrastructure/` mirrors
  the target paths; `append/` holds blocks added to root `variables.tf`/`outputs.tf`). Change the
  Terraform here, never inline in the script; `scripts/check_template_drift.py` compares it with
  the live repo.
- `${CLAUDE_SKILL_DIR}/deploy.sh` — execute: `plan` (auth check, bucket check, saved plan) and `apply` (reviewed plan only).
- [`docs/known-issues/iam-propagation.md`](../../../docs/known-issues/iam-propagation.md) — read: the shared IAM propagation gotcha.
- `<infra-repo>/docs/naming-conventions.md` — read: naming rules (sibling repo).
