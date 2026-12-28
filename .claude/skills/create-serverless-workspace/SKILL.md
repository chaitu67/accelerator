---
name: create-serverless-workspace
description: Provisions a serverless-only Databricks-on-AWS workspace (compute_mode SERVERLESS, no AWS resources) through Terraform, with a reviewed plan before any apply. Use when the user asks for a serverless workspace, or a workspace with no VPC, IAM role, or S3 bucket in their AWS account. Not for classic workspaces with a Databricks-managed VPC (use create-workspace).
metadata:
  layer: platform
  kind: capability
  risk: writes-infra
  requires: [check-prerequisites, check-cicd-prerequisites]
---

# Create a serverless Databricks workspace

## Goal

Create a serverless-only Databricks workspace on AWS (`compute_mode = "SERVERLESS"`) in the
infra repo's `infrastructure/` Terraform project, against the S3-backed remote
state. Databricks runs all compute in its own compute plane and manages default storage, so
nothing is created in the user's AWS account: no cross-account IAM role, root S3 bucket, or VPC.
Classic workspaces and Unity Catalog objects inside the workspace are out of scope.

## When to use

### Use when

- The user asks for a serverless, serverless-only, or "no VPC" Databricks workspace.
- A second (or Nth) serverless workspace is needed: one more entry in the committed
  `serverless_workspaces.auto.tfvars`, never a CI workflow or GitHub repo variable change.

### Do not use when

- The user wants a classic workspace whose clusters run in their own AWS account (Databricks-
  managed VPC) — use `create-workspace`. If unclear which, ask: the cost model and blast radius
  differ (see Step 1).
- The user wants a catalog, schema, or external location — use `create-catalog`.
- The user wants groups or grants — use `manage-catalog-access`.
- The workspace belongs to an organization rollout (one per business unit × tier) — use
  `manage-organization`; the 01-pattern module owns those workspaces.
- The CI/CD foundation is not in place yet — run `check-cicd-prerequisites` first.

## Inputs

### From the user

Ask before touching any file; never guess or silently default anything with real consequences.
Use `AskUserQuestion` for the ones with real tradeoffs.

- **Classic or serverless** — confirm serverless is what they want: no clusters in their AWS
  account, serverless compute only, Databricks-managed storage. If they need classic clusters,
  instance profiles, or their own VPC, stop and route to `create-workspace`.
- **Map key/slug** — the `serverless_workspaces` map key; keys the `serverless_workspace_urls`
  output. Convention: same as `workspace_name` unless there is a reason to differ.
- **Workspace name** — the workspace's visible name (`workspace_name`). Renaming it later destroys
  and recreates the workspace (ForceNew), so settle it now.
- **AWS region** — default: the existing `aws_region` in `terraform.tfvars`. Serverless is not
  offered in every region; confirm the region supports it.
- **Pricing tier** — PREMIUM or ENTERPRISE. Default PREMIUM; ask rather than assume.
- **Workspace admins (`admin_emails`)** — account user emails to get ADMIN on this workspace.
  Account-admin status alone does not grant workspace access; with an empty list nobody can log
  in until someone assigns access by hand. Default: the user's own account email, confirmed. Each
  email must already be a user in the Databricks account.
- **CI service principal (`admin_service_principals`)** — application IDs of service principals
  to get ADMIN, so CI can manage workspace-level resources (catalogs, grants). Default: the
  environment's CI principal, the `DATABRICKS_CLIENT_ID` repo variable, confirmed. One principal
  per environment: never list the prod principal on a dev workspace or the reverse.
- **Deploying service principals (`user_service_principals`)** — application IDs that get USER,
  not ADMIN, e.g. the standard-datasets repo's CI identity (`bootstrap-datasets-repo`). Default:
  empty. Their data access comes from Unity Catalog grants, not from this assignment.
- **Databricks account ID** — from the Account Console (top right). Always confirm explicitly,
  even when discoverable: a workspace under the wrong account is a real, costly mistake. Needed
  once; shared with classic workspaces.
- **Local account login** — `DATABRICKS_ACCOUNT_ID` and `DATABRICKS_ACCOUNT_PROFILE` (default
  `ACCOUNT`) in `accelerator/.env`, set and logged in through `manage-auth`. `deploy.sh` refuses
  to run if `.env`'s account ID differs from `account.auto.tfvars`.

### From the repo

- `<infra-repo>/infrastructure/terraform.tfvars` (gitignored, optional) — existing `aws_region`.
- `accelerator/.env` — the account and workspace profiles `deploy.sh` hands to Terraform.
- `<infra-repo>/infrastructure/serverless_workspaces.auto.tfvars` (committed) — existing entries.
- `<infra-repo>/infrastructure/account.auto.tfvars` (committed) — `databricks_account_id`, if set.
- `<infra-repo>/infrastructure/backend.tf` — must already point at the S3 backend.

### From upstream skills

- `check-prerequisites` and `check-cicd-prerequisites` — base Terraform environment, remote
  backend, OIDC role, CI pipeline confirmed.

## Prerequisites

- [ ] `check-prerequisites`'s `check.sh` passes (or passed earlier in this session).
- [ ] `check-cicd-prerequisites`'s `check.sh` passes, so the first apply writes to the S3 backend.
      If it reports the backend as local, run `setup-remote-backend` first.
- [ ] The user is a Databricks account admin: creating a workspace is an account-level operation.
      `deploy.sh` triggers the account login for a local plan.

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

**The pattern.** Same as `create-workspace`: one reusable `modules/serverless_workspace` module,
instantiated via `for_each` over a `serverless_workspaces` map (root `variables.tf` and
`serverless_workspaces.tf`), with values in a committed, non-secret
`serverless_workspaces.auto.tfvars`. It is a separate module, not a flag on `modules/workspace`,
because the provider rejects `credentials_id`, `storage_configuration_id`, and `network_id` when
`compute_mode = "SERVERLESS"`, and those are exactly what `modules/workspace` creates first.

### Step 1: Gather details and write the tfvars entry

Collect and confirm every input above. Say plainly what the user is getting: one billed Databricks
workspace and nothing in AWS. Then add an entry to the `serverless_workspaces` map in
`<infra-repo>/infrastructure/serverless_workspaces.auto.tfvars` (create the file if missing, with a
header comment like the other `*.auto.tfvars` files). Fields: `workspace_name`, `aws_region`,
`pricing_tier`, `admin_emails`, `admin_service_principals`, `user_service_principals`. The file is committed: none of this is secret, and it all appears
in every plan.

First time only, write `databricks_account_id` into `<infra-repo>/infrastructure/account.auto.tfvars`
(committed). Local auth (profiles) lives in `accelerator/.env`, not in any tfvars file.

### Step 2: Scaffold the module

Run exactly:

```
bash ${CLAUDE_SKILL_DIR}/implement.sh
```

Idempotent. Inside `<infra-repo>/infrastructure/` it scaffolds `mws_provider.tf` (the account-level
provider, only if `create-workspace` has not already created it),
`modules/serverless_workspace/{versions,variables,main,outputs}.tf`, root
`serverless_workspaces.tf`, the `serverless_workspaces` variable, and two aggregated outputs. It
never overwrites a file and never writes Step 1's values; after the first serverless workspace it
reports "Nothing to do".

### Step 3: Plan

Default — **A. Through the CI/CD pipeline.** Commit what Step 2 scaffolded (first time only) plus
the Step 1 tfvars edits, then branch, push, and open a PR with `open-terraform-pr`.
`terraform-plan.yml` posts the plan as a PR comment.

Escape hatch — **B. Locally**, for a fast review loop (same S3 state either way):

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh plan
```

It checks account-level auth (running `databricks auth login` against
`https://accounts.cloud.databricks.com` if needed), then `terraform init` and
`terraform plan -out=tfplan`.

Either way, show the plan. Expect only `databricks_mws_workspaces` and one
`databricks_mws_permission_assignment` per admin; **an `aws_*` resource in this plan means
something is wrong** — stop and investigate. Call out any destroy on its own line.

### Step 4: Apply after review

Get explicit confirmation first: this creates a real, billed Databricks workspace. Never
auto-apply.

- **A.** Merge the PR to `main`; `terraform-apply.yml` pauses for approval if the `production`
  GitHub Environment has required reviewers, then applies.
- **B.** Only if the user explicitly overrides the repo's never-apply-locally rule:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh apply
```

It applies exactly the reviewed `tfplan` (refuses if none is saved), then prints outputs.

### Step 5: Validate

Check `serverless_workspace_statuses` (or the Account Console) until the new slug reads
`RUNNING`, then confirm an admin from `admin_emails` can open the URL in
`serverless_workspace_urls`. If either fails, see Known issues, fix, and return to Step 3.

## Outputs

### Files changed

- `<infra-repo>/infrastructure/serverless_workspaces.auto.tfvars` — new map entry; committed.
- `<infra-repo>/infrastructure/account.auto.tfvars` — `databricks_account_id`, first time; committed.
- First run only: `mws_provider.tf` (if missing), `modules/serverless_workspace/*.tf`,
  `serverless_workspaces.tf`, `variables.tf`, `outputs.tf`; committed.
- `<infra-repo>/infrastructure/tfplan` — local plan file (option B); deleted after apply.

### Report to the user

- PR link (option A) or the plan summary, with destroys on their own line.
- Confirmation that the plan contains no AWS resources.
- After apply: the workspace URL and status, and whether an admin could log in.

## Verification

- `terraform output serverless_workspace_urls` and `terraform output serverless_workspace_statuses`
  in `<infra-repo>/infrastructure/` show the new slug, with status `RUNNING`.
- `terraform state list | grep aws_` shows nothing new from this change.

## Rules

### Always

- Terraform reaches real infra only through a PR and CI; show the plan and get explicit approval
  before any apply.
- Apply only from a reviewed plan.
- Confirm the Databricks account ID, the workspace name, and that serverless (not classic) is
  intended.
- Follow `docs/naming-conventions.md`. Its `<org>_<bu>_<env>` workspace rule covers
  01-pattern workspaces only; a standalone workspace from this skill is not bound by it, but use it
  when the user says the workspace is for a specific business unit and tier.
- Keep one resource type per PR; use generic example names (`sales`, `finance`, `analytics`).
- Add a workspace as a committed `serverless_workspaces.auto.tfvars` entry only.

### Never

- Never apply locally (`deploy.sh apply`) unless the user explicitly overrides the repo rule in
  those words.
- Never auto-apply, and never `terraform destroy` unless the request says so in those words.
- Never set `credentials_id`, `storage_configuration_id`, or `network_id` on this module, and
  never add AWS resources to it; a need for them means the user wants `create-workspace`.
- Never rename `workspace_name` on a running workspace without warning that it destroys and
  recreates the workspace.
- Never put real per-workspace values anywhere but the committed `.auto.tfvars` files.
- Never edit `.github/workflows/*.yml` or run `gh variable set` to add a workspace.

## Known issues

- **Region availability.** Serverless workspaces are not available in every AWS region; apply
  fails if the region does not support them. Pick a supported region and re-plan.
- **Admin email not in the account.** `data.databricks_user.admins` fails at plan time if an
  `admin_emails` entry is not an existing account user. Add the user in the Account Console first,
  or remove the entry.
- **Benign deprecation warning.** Plan/apply warn that `account_id` on `databricks_mws_*` resources
  should be set in the provider config. Ignore it, as in `create-workspace`: the pinned provider
  still requires the argument on `databricks_mws_workspaces`.

## References

- `${CLAUDE_SKILL_DIR}/implement.sh` — execute: scaffolds the account provider (if missing), `modules/serverless_workspace`, and wiring.
- `${CLAUDE_SKILL_DIR}/templates/` — read: the Terraform `implement.sh` copies in (`infrastructure/` mirrors
  the target paths; `append/` holds blocks added to root `variables.tf`/`outputs.tf`). Change the
  Terraform here, never inline in the script; `scripts/check_template_drift.py` compares it with
  the live repo.
- `${CLAUDE_SKILL_DIR}/deploy.sh` — execute: `plan` (account auth check, saved plan) and `apply` (reviewed plan only).
- `docs/naming-conventions.md` — read: naming rules (sibling repo).
