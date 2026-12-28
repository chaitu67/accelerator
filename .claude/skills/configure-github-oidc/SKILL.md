---
name: configure-github-oidc
description: Sets up keyless GitHub Actions authentication to AWS and Databricks for the infra repo, trusted only by that repo, and records the non-secret CI settings as repo variables. Use when the CI/CD audit reports the OIDC provider, role, or repo variables/secrets missing, or the user asks to set up AWS or Databricks auth for CI/CD. Not for shared Terraform state (use setup-remote-backend).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-infra
  requires: [check-prerequisites, check-cicd-prerequisites]
---

# Configure GitHub OIDC

## Goal

Let CI authenticate to AWS and Databricks without a human's browser session or a long-lived
secret: an AWS IAM OIDC provider + role trusted only by this GitHub repo, Databricks Workload
Identity Federation (service principal + federation policies, no secret) by default, and every
non-secret value (role ARN, region, Databricks host, client ID) as a GitHub Actions repo variable.
It never creates a static AWS key and never handles a secret value; PAT/OAuth-M2M remain fallbacks
whose one secret the user sets themselves.

## When to use

### Use when

- `check-cicd-prerequisites` reports the OIDC provider/role or repo variables/secrets missing.
- The user asks to set up AWS or Databricks auth for GitHub Actions CI/CD.
- A workflow needs a genuinely new trigger context (a new environment name, `workflow_dispatch`).
- `infrastructure/` gained new resource types needing additional AWS permissions (re-run Step 2).

### Do not use when

- CI needs shared Terraform state — use `setup-remote-backend` instead.
- The workflow files are missing — use `create-cicd-workflows` instead.
- The user needs local AWS/Databricks login — use `manage-auth`.

## Inputs

### From the user

- **AWS identity to create resources under** — run `aws sts get-caller-identity` and show the
  account. The OIDC provider and role are created there, and it is the same account
  `create-workspace` will later deploy real infrastructure into via this pipeline. Confirm it;
  getting this wrong authorizes CI against the wrong AWS account before anything real is deployed.
  No default.
- **GitHub repo slug** (`owner/repo`) — the trust subject. Default: derive from `databricks`'s
  `origin` remote; confirm rather than assuming a fork/mirror isn't in play.
- **GitHub Environment name for apply** — part of the AWS and Databricks subjects for the apply
  workflow, so it must match exactly what `create-cicd-workflows` scaffolds and what's configured
  under Settings → Environments on GitHub. Default `production` (matching `terraform-apply.yml`).
- **Databricks workspace URL** (`databricks_host`, e.g. `https://<workspace>.cloud.databricks.com`)
  — `terraform.tfvars` is gitignored (per `scaffold-infrastructure`), so CI has no local file to
  read it from; it is recorded as a **repo variable** in Step 4. Not a secret — a workspace URL
  alone grants no access. Default: `DATABRICKS_WORKSPACE_HOST` from `accelerator/.env`, which the
  scripts use when the argument is omitted; confirm it is the workspace CI should target.
  **Optional before the first workspace exists**: pass `-` and CI is set up account-level only;
  Step 6 connects it once the first workspace is RUNNING.
- **Grant the CI service principal account admin?** (federated only) — needed for CI to create
  workspaces, account groups and other account-level resources. It is a broad role; ask, and
  pass `--grant-account-admin` only on an explicit yes.
- **Databricks CI credential type** — default **federated** unless the user has a specific reason
  (e.g. no account-admin access available to whoever is running this skill):
  - **Federated / Workload Identity (recommended)**: no secret at all. Requires an account admin
    (Step 3 checks/uses the local `ACCOUNT` profile) and `<infra-repo>/infrastructure`'s
    `providers.tf`/`variables.tf` to support `auth_type = "github-oidc"` + `client_id` (see
    `databricks_auth_type`/`databricks_client_id` in `variables.tf`; if a fresh infra repo
    doesn't have these yet, add them the same way before Step 3).
  - **Personal access token (PAT)**: simplest, but tied to the human who created it. Generate one
    in the workspace (Settings → Developer → Access tokens). Fine for a workshop/test setup.
  - **Service principal + OAuth client secret (M2M)**: not tied to a human, but the secret still
    needs periodic rotation — federation is strictly better where account-admin access is available.

### From the repo

- `<infra-repo>/infrastructure/backend.tf` — state bucket, region, and lock table (if any) for the
  role's inline policy.
- `<infra-repo>/infrastructure/variables.tf` — `databricks_auth_type`/`databricks_client_id` support.

### From upstream skills

- State bucket (and DynamoDB lock table, only if configured instead of S3-native locking) from
  `setup-remote-backend`.

## Prerequisites

- [ ] `check-prerequisites` and `check-cicd-prerequisites` pass for everything except the items
      this skill fixes (AWS auth locally, `gh` installed).
- [ ] For federation: **account-level** Databricks auth via the local `ACCOUNT` profile (the same
      one `create-workspace`'s `deploy.sh` sets up) — federation policies are account-admin
      territory, not workspace-level.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather and confirm details
- [ ] Step 2: Create the AWS OIDC provider and role
- [ ] Step 3: Set up Databricks Workload Identity Federation (if federated)
- [ ] Step 4: Set repo variables and hand off any secret
- [ ] Step 5: Validate
- [ ] Step 6: Connect CI to the first workspace (later, once it exists)
```

Always in this order.

### Step 1: Gather and confirm details

A conversation, not a script. Collect every input above; confirm the AWS account, repo slug and
workspace URL rather than guessing.

### Step 2: Create the AWS OIDC provider and role

Execute:

```
bash ${CLAUDE_SKILL_DIR}/setup-oidc.sh <owner/repo> [apply-environment-name]
```

Idempotent:

- Creates the `token.actions.githubusercontent.com` OIDC provider in this AWS account if it
  doesn't already exist (reused across every repo that wants GitHub Actions OIDC in this
  account — not recreated per-repo).
- Creates IAM role `github-actions-<repo-name>-terraform` if it doesn't exist, with a trust policy
  scoped to exactly the two subjects this repo's workflows ever present —
  `repo:<owner>/<repo>:pull_request` (for `terraform-plan.yml`) and
  `repo:<owner>/<repo>:environment:<apply-environment-name>` (for `terraform-apply.yml`'s
  job-level `environment:`, default `production`) — not a `repo:<owner>/<repo>:*` wildcard. This
  matches the Databricks federation side's precision; it was confirmed empirically via CloudTrail
  against every historical `AssumeRoleWithWebIdentity` call for this repo before narrowing it.
- Attaches an inline policy granting what the `infrastructure/` project's resources need:
  read/write on the S3 state bucket (plus the DynamoDB lock table, only if `setup-remote-backend`
  was configured with one instead of S3-native locking), and the IAM/S3-adjacent AWS actions
  `create-workspace`'s `workspace.tf` uses. The script only ever adds statements, never removes
  ones a prior run added, so a hand-added policy tweak survives a re-run.

### Step 3: Set up Databricks Workload Identity Federation (if federated)

Skip if Step 1 chose PAT or M2M. Execute:

```
bash ${CLAUDE_SKILL_DIR}/setup-databricks-federation.sh <owner/repo> <databricks-host|-> [environment-name] [account-profile] [--grant-account-admin] [--assign-workspace] [--purpose NAME]
```

Idempotent. Requires the local `ACCOUNT` Databricks CLI profile to be authenticated (an account
admin operation — the script checks and prints the exact `databricks auth login` command if not,
as `create-workspace`'s `deploy.sh` does for workspace creation):

1. Creates an account-level service principal named `github-actions-<repo-name>-<purpose>` if it
   doesn't already exist (matched by display name). `--purpose` defaults to `terraform`; the
   standard-datasets repo uses `bundle` (`bootstrap-datasets-repo`).
2. Reports whether it has the `account_admin` role, and grants it only with
   `--grant-account-admin` (after the user's explicit yes in Step 1).
3. Workspace access: Terraform-managed workspaces get the service principal through their
   `admin_service_principals` entry (its application ID), so by default the script assigns
   nothing. `--assign-workspace` assigns it to the target workspace with `USER` permission (the
   minimal grant — if the Terraform-managed resources need more, e.g. catalog or cluster-policy
   access, grant that manually in the workspace; the script deliberately doesn't guess a broader
   scope) for a workspace Terraform does not manage. With no host (`-`) this is skipped.
4. Creates **two** federation policies on that service principal (skipped if a matching one
   already exists, checked by subject):
   - `repo:<owner>/<repo>:pull_request` — for `terraform-plan.yml`, which runs on PRs outside any
     GitHub Environment.
   - `repo:<owner>/<repo>:environment:<environment-name>` — for `terraform-apply.yml`, which runs
     inside the `production` (or chosen) GitHub Environment.

   Both use issuer `https://token.actions.githubusercontent.com` and audience
   `https://github.com/<owner>` (GitHub's default OIDC token audience — matches what a workflow's
   ID token presents without extra configuration).
5. Sets `DATABRICKS_CLIENT_ID` as a GitHub repo variable (the service principal's application
   ID — **not secret**, it grants no access without a matching federation policy).

No `gh secret set` is needed for Databricks on this path.

### Step 4: Set repo variables and hand off any secret

Execute:

```
bash ${CLAUDE_SKILL_DIR}/setup-secrets.sh <owner/repo> <databricks-host|-> [pat|service-principal|federated]
```

- Sets non-secret **repo variables** via `gh variable set`: `AWS_ROLE_TO_ASSUME` (the role ARN
  from Step 2), `AWS_REGION`, and `DATABRICKS_HOST` (the workspace URL from Step 1; left unset
  when the host is `-`). Plain variables, visible in the Actions UI.
- `federated`: done — Step 3 already set `DATABRICKS_CLIENT_ID`; no secret to hand off.
- `pat` or `service-principal`: **prints the exact command** for the user to run in their own
  terminal (see the script's output for the exact `gh variable set`/`gh secret set` lines). The
  script never asks for, receives, or transmits the secret value.

### Step 5: Validate

Re-run `check-cicd-prerequisites` to confirm the OIDC provider/role and repo variables/secrets are
present (names only — values are never checked or displayed). If anything is `[MISSING]`, fix and
return to the failing step. Then move on to `create-cicd-workflows`.

### Step 6: Connect CI to the first workspace (later, once it exists)

Run this only when Step 4 left `DATABRICKS_HOST` unset and the first workspace (with the CI
service principal's application ID in its `admin_service_principals`) is RUNNING. Execute:

```
bash ${CLAUDE_SKILL_DIR}/setup-secrets.sh <owner/repo> <workspace-url> federated
```

Then set `DATABRICKS_WORKSPACE_HOST` in `.env` with `manage-auth/auth.sh set` so local runs target
the same workspace, and re-run `check-cicd-prerequisites`.

## Outputs

### Files changed

- None in the repo. AWS: OIDC provider, IAM role `github-actions-<repo-name>-terraform` and its
  inline policy. Databricks: service principal, workspace assignment, two federation policies.
  GitHub: repo variables `AWS_ROLE_TO_ASSUME`, `AWS_REGION`, `DATABRICKS_HOST`,
  `DATABRICKS_CLIENT_ID`.

### Report to the user

- AWS account, role ARN, and the two trust subjects.
- Databricks credential type; for federated, the service principal and its two policy subjects.
- Repo variables set; for PAT/M2M, the exact `gh secret set` command they must run themselves.
- Any extra workspace grants the service principal may need beyond `USER`.

## Verification

- `check-cicd-prerequisites` reports the OIDC provider, role, repo variables and Databricks
  credential `[OK]`.
- `aws iam get-role --role-name github-actions-<repo-name>-terraform` shows the trust policy with
  exactly the two subjects.

## Rules

### Always

- Confirm the AWS account (`aws sts get-caller-identity`), repo slug and workspace URL; never guess.
- Scope the AWS trust policy to the specific `owner/repo`, and the Databricks federation policies
  tighter still — to the exact `pull_request` or `environment:<name>` subject.
- Grant the AWS inline policy only what `infrastructure/`'s current resources need, including
  what destroying them needs, and any script-made Databricks workspace assignment `USER`, not
  `ADMIN` (workspace admin comes from Terraform's `admin_service_principals`).
- Ask before granting the CI service principal `account_admin`; pass `--grant-account-admin`
  only on an explicit yes.
- Leave `terraform apply` to the pipeline: changes reach infrastructure only through a PR and CI.

### Never

- Never create or handle a static AWS access key/secret — OIDC is the only AWS auth path.
- Never ask the user to paste a Databricks token or OAuth secret into the conversation — always a
  `gh secret set` command run in their own terminal, matching `manage-auth`.
- Never trust an entire GitHub org or a `repo:*` / `repo:<owner>/<repo>:*` wildcard.
- Never delete or narrow an existing OIDC provider, IAM role, service principal, or federation
  policy — only create what's missing and add policy statements ("never overwrite").
- Never grant `AdministratorAccess` to the CI role.
- Never assign the CI service principal to a Terraform-managed workspace by script; it would
  conflict with that workspace's `admin_service_principals` resource.
- Never use a real company's name in examples — the repos are public.

## Known issues

- A new trigger context (new environment name, `workflow_dispatch`, etc.) fails auth exactly like
  a typo'd repo slug. Re-run `setup-oidc.sh` with the new environment name, or extend the subject
  list directly.
- New resource types in `infrastructure/` may need AWS permissions the role lacks; CI then fails
  with AccessDenied even though local runs (broader personal profile) work. Re-run Step 2.
- If `backend.tf` has no active S3 backend yet, `setup-oidc.sh` attaches the policy without
  state-backend access; re-run it after `setup-remote-backend`.
- Rationale for OIDC/federation over long-lived secrets: [oidc-rationale.md](oidc-rationale.md).

## References

- `${CLAUDE_SKILL_DIR}/setup-oidc.sh` — execute: AWS OIDC provider, IAM role and inline policy.
- `${CLAUDE_SKILL_DIR}/setup-databricks-federation.sh` — execute: Databricks service principal,
  workspace assignment, federation policies, `DATABRICKS_CLIENT_ID` variable.
- `${CLAUDE_SKILL_DIR}/setup-secrets.sh` — execute: repo variables and the printed secret hand-off.
- [oidc-rationale.md](oidc-rationale.md) — read: why OIDC/federation instead of long-lived keys,
  and why the policies are minimal.
