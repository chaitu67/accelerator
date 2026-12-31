---
name: create-cicd-workflows
description: Scaffolds the GitHub Actions pipeline for the infra repo's Terraform: a plan workflow on pull requests that posts the plan for review, and an apply workflow on merge to main behind a required-reviewer approval gate. Use when the CI/CD audit reports workflow files missing, or the user asks to create the pipeline files. Not for submitting a change through the pipeline (use open-terraform-pr).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-code
  requires: [setup-remote-backend, configure-github-oidc]
---

# Create the CI/CD workflows

## Goal

Write `.github/workflows/terraform-plan.yml` and `.github/workflows/terraform-apply.yml` into the
infra repo — the pipeline itself, running against the remote state and assumable AWS role
the earlier skills set up. It never overwrites an existing workflow file and does not configure
the GitHub Environment (a GitHub UI repo-settings change).

## When to use

### Use when

- `check-cicd-prerequisites` reports workflow files missing.
- The user asks to create or scaffold the CI/CD pipeline files for Databricks Terraform, after the
  remote backend and OIDC role already exist.

### Do not use when

- A change is ready to go through the pipeline — use `open-terraform-pr` instead.
- An existing workflow needs changing — edit it directly rather than re-running this skill.
- The backend or OIDC role is missing — use `setup-remote-backend` / `configure-github-oidc` first.

## Inputs

### From the user

- **GitHub Environment for apply** — what gates `terraform apply`. Default: `production` with
  required reviewers configured (Settings → Environments in the infra repo on GitHub — a
  repo-settings change in the GitHub UI, not something `gh`/Terraform manages here). Ask whether
  they already have it (or want the skill to assume it). If not, tell them to create it before
  merging anything that would trigger `terraform-apply.yml`: without required reviewers the
  environment gate is a no-op and apply runs unattended on every merge to `main`.

### From the repo

- `.github/workflows/` in the infra repo — existing workflow files are reused as-is.

### From upstream skills

- Repo variables `AWS_ROLE_TO_ASSUME`, `AWS_REGION`, `DATABRICKS_HOST`, `DATABRICKS_CLIENT_ID`
  (or a Databricks credential secret on the PAT/M2M path) from `configure-github-oidc`.

## Prerequisites

- [ ] `check-cicd-prerequisites` passes (run it or confirm) — these workflow files assume
      `AWS_ROLE_TO_ASSUME`/`AWS_REGION` repo variables and a Databricks credential already exist
      (from `configure-github-oidc`). A workflow referencing a variable/secret that doesn't exist
      fails on its first run, not at scaffold time — check first rather than finding out from a
      broken Actions run.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Confirm the apply environment
- [ ] Step 2: Scaffold the workflow files
- [ ] Step 3: Adjust the Databricks credential step if not federated
- [ ] Step 4: Validate
```

### Step 1: Confirm the apply environment

Ask about the `production` GitHub Environment (see Inputs). `terraform-apply.yml` always targets
`production` by name; if the user wants a different name, tell them to rename it consistently in
both the workflow file and their GitHub Environment settings rather than silently picking another.

### Step 2: Scaffold the workflow files

Execute:

```
bash ${CLAUDE_SKILL_DIR}/scaffold.sh
```

Idempotent — writes `.github/workflows/terraform-plan.yml` and
`.github/workflows/terraform-apply.yml` into the infra repo only if they don't already
exist; an existing file with either name is left untouched and reused as-is (same convention as
`scaffold-infrastructure`).

**`terraform-plan.yml`** — triggers on `pull_request` (any branch) touching `infrastructure/**`:

1. Checks out the repo, configures AWS credentials via OIDC
   (`aws-actions/configure-aws-credentials`, assuming `AWS_ROLE_TO_ASSUME`) — no AWS access key
   anywhere in the workflow.
2. Sets `TF_VAR_databricks_auth_type=github-oidc` and `TF_VAR_databricks_client_id` (from the
   `DATABRICKS_CLIENT_ID` repo variable) so the `databricks` Terraform provider authenticates via
   Workload Identity Federation — no Databricks secret in this workflow either.
3. Runs `terraform fmt -check`, `terraform init`, `terraform validate`, `terraform plan`.
4. Posts the plan output as a comment on the PR (via `actions/github-script`), so reviewers see
   exactly what would change without needing repo/AWS access themselves.
5. Never runs `apply` — read-only against real infrastructure.

**`terraform-apply.yml`** — triggers on `push` to `main` touching `infrastructure/**`:

1. Same checkout + OIDC auth + Databricks credential setup as the plan workflow.
2. Runs inside the `production` GitHub Environment — if it has required reviewers configured, the
   job pauses for manual approval (this is what actually gates `apply`; the workflow YAML alone
   can't enforce approval without the Environment's own protection rules).
3. Runs `terraform init`, `terraform plan -out=tfplan`, `terraform apply tfplan` —
   plan-then-apply-the-saved-plan, the same discipline `create-workspace` uses for its local
   `deploy.sh`, so what gets approved is exactly what gets applied.

### Step 3: Adjust the Databricks credential step if not federated

If `configure-github-oidc` used the PAT/OAuth-M2M path instead of federation, swap the
`TF_VAR_databricks_auth_type`/`TF_VAR_databricks_client_id` step in both workflows for the
matching `TF_VAR_databricks_token` (or `_client_secret`) env var read from a repo secret
(`${{ secrets.<NAME> }}`).

### Step 4: Validate

Re-run `check-cicd-prerequisites`; the workflow-files item must be `[OK]`. Read both files back
and confirm `environment: production` (or the agreed name) on the apply job and
`plan -out=tfplan` before `apply tfplan`. If anything is off, fix and repeat.

## Outputs

### Files changed

- `<infra-repo>/.github/workflows/terraform-plan.yml` — new, committed via `open-terraform-pr`.
- `<infra-repo>/.github/workflows/terraform-apply.yml` — new, committed via `open-terraform-pr`.

### Report to the user

- Which files were written and which already existed and were reused.
- Whether the `production` Environment with required reviewers exists; if not, that it must be
  created before any merge that triggers apply.
- Next step: submit the files through `open-terraform-pr`.

## Verification

- Both files exist under `.github/workflows/` and `check-cicd-prerequisites` reports them `[OK]`.
- The apply job declares the agreed `environment:` and applies only the saved `tfplan`.

## Rules

### Always

- Keep `terraform-apply.yml` targeting the `production` GitHub Environment by name unless renamed
  consistently in both places.
- Keep a `plan -out=tfplan` before `terraform apply` in the same job (plan-before-apply).
- Take the Terraform version from `<infra-repo>/tool-versions` (`TERRAFORM_VERSION`, loaded into
  `$GITHUB_ENV` and passed as `terraform_version`); never let `setup-terraform` float to latest.
- Put non-secret, per-deployment config (names, regions, bucket names, tiers, account IDs) in a
  committed `*.auto.tfvars` or `*.auto.tfvars.json` inside `infrastructure/`; reserve `TF_VAR_*`/
  repo-variable wiring for CI identity plumbing — `databricks_host`, `databricks_auth_type`,
  `databricks_client_id`. Background: [tfvars-convention.md](tfvars-convention.md).
- A new instance of an existing resource type (e.g. a second workspace) is a committed
  `*.auto.tfvars` edit, never a workflow or repo-variable change.

### Never

- Never overwrite an existing `terraform-plan.yml`/`terraform-apply.yml`.
- Never hardcode an AWS access key, Databricks token, or any other secret value in a workflow —
  every credential comes from the OIDC role or a repo secret referenced by name.
- Never commit a secret; use `gh secret set` and `${{ secrets.<NAME> }}`.
- Never run `terraform apply` from this skill — apply happens only inside the pipeline.

## Known issues

- A missing repo variable/secret only surfaces on the first Actions run, not at scaffold time.
- Without required reviewers on the `production` Environment, apply runs unattended on every merge
  to `main`.
- Earlier per-variable `TF_VAR_` wiring caused two real CI failures (a forgotten `TF_VAR_` line,
  and a defaulted value silently used instead of erroring) — see
  [tfvars-convention.md](tfvars-convention.md).

## References

- `${CLAUDE_SKILL_DIR}/scaffold.sh` — execute: writes both workflow files if absent.
- [tfvars-convention.md](tfvars-convention.md) — read: why non-secret config goes in committed
  `*.auto.tfvars` rather than `TF_VAR_*`/repo variables.
