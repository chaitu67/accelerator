---
name: check-cicd-prerequisites
description: Audits, read-only, everything GitHub Actions CI/CD needs to run Terraform plan and apply for the infra repo, and names the fix for each gap. Use when the user asks what is needed to set up CI/CD for Databricks Terraform, or before creating or trusting the pipeline. Not for checking the local Terraform toolchain and logins (use check-prerequisites).
metadata:
  layer: foundation
  kind: bootstrap
  risk: read-only
  requires: []
---

# Check CI/CD prerequisites

## Goal

Run one read-only pass over everything GitHub Actions CI/CD needs for the `<infra-repo>/infrastructure`
Terraform project and name the exact fix for each gap. It mirrors `check-prerequisites` for the
CI/CD layer and never installs, configures, writes, or authenticates anything itself.

## When to use

### Use when

- The user asks what is needed to set up CI/CD for Databricks Terraform.
- Before `create-cicd-workflows`, to confirm the environment is actually ready.
- After each of `setup-remote-backend`, `configure-github-oidc`, `create-cicd-workflows`, to
  confirm the gap closed.

### Do not use when

- Only the local Terraform setup (CLIs, AWS/Databricks auth, `terraform.tfvars`) is in
  question — use `check-prerequisites` instead.
- The user wants a gap fixed — run the skill this check names.

## Inputs

### From the user

- None.

### From the repo

- `<infra-repo>/infrastructure/backend.tf` — whether an active `backend "s3"` block exists.
- The infra repo's `origin` remote — the GitHub `owner/repo` to audit.
- `.github/workflows/terraform-plan.yml`, `.github/workflows/terraform-apply.yml` in the
  infra repo — whether they exist.

### From upstream skills

- None.

## Prerequisites

- [ ] Run from inside the accelerator repo, or anywhere: the script resolves the accelerator repo
      root itself (via `git rev-parse --show-toplevel`), so it works regardless of the caller's cwd.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Run the audit
- [ ] Step 2: Route each gap to its fix
- [ ] Step 3: Re-run until green
```

### Step 1: Run the audit

Execute:

```
bash ${CLAUDE_SKILL_DIR}/check.sh
```

It prints `[OK]` / `[WARN]` / `[MISSING]` per item and exits non-zero if anything required is
missing. It checks, in order:

1. **Base Terraform prerequisites** — delegates to `check-prerequisites`'s `check.sh` first;
   CI/CD can't be ready if the base Terraform setup isn't.
2. **GitHub remote** — the infra repo has a GitHub `origin` remote (not another host);
   reports the `owner/repo` the CI/CD skills will target.
3. **`gh` CLI** — installed and authenticated (`gh auth status`).
4. **Remote Terraform backend** — `backend.tf` has an active (uncommented) `backend "s3"` block,
   not the local-state default `scaffold-infrastructure` leaves in place.
5. **AWS OIDC provider + role** — an IAM OIDC identity provider for
   `token.actions.githubusercontent.com` exists in the AWS account, and an IAM role trusting this
   specific `owner/repo` exists.
6. **GitHub repo variables/secrets** — `AWS_ROLE_TO_ASSUME` and `AWS_REGION` set as repo
   variables; a Databricks credential (`DATABRICKS_TOKEN` or
   `DATABRICKS_CLIENT_ID`/`DATABRICKS_CLIENT_SECRET`) set (see Known issues for which is a
   variable and which a secret). `DATABRICKS_HOST` is a warning, not a gap, until the first
   workspace exists.
7. **Workflow files** — `.github/workflows/terraform-plan.yml` and
   `.github/workflows/terraform-apply.yml` present in the infra repo.
8. **GitHub guard rails** — a `production` environment with a required reviewer, and branch
   protection on `main`.

### Step 2: Route each gap to its fix

Each `[MISSING]` line names the fix:

- Base Terraform prerequisites missing → run `check-prerequisites` (it names the specific sub-fix).
- `gh` not installed → run `setup-local-env`.
- `gh` not authenticated (or `.env` missing) → run `manage-auth` (`auth.sh login github`, browser).
- Local backend still in use → run `setup-remote-backend`.
- OIDC provider/role missing → run `configure-github-oidc`.
- Repo variables/secrets missing → run `configure-github-oidc` (variables); it also prints the
  exact `gh secret set` command for the Databricks credential, since that step needs a human to
  supply the actual secret value.
- Workflow files missing → run `create-cicd-workflows`.
- `production` environment or `main` protection missing → run `configure-github-repo`.
- `DATABRICKS_HOST` warning after the first workspace exists → `configure-github-oidc` Step 6.

Run order for the fixes: `setup-remote-backend` / `configure-github-oidc` first, then
`create-cicd-workflows` last — its workflow files assume the backend and OIDC role already exist.

### Step 3: Re-run until green

Re-run `bash ${CLAUDE_SKILL_DIR}/check.sh` after each fix to confirm the gap is closed before
moving on. When it is all green, move on to `create-workspace`, the first skill that creates real
infrastructure; from then on every Terraform change goes through `open-terraform-pr`.

## Outputs

### Files changed

- None.

### Report to the user

- The `owner/repo` audited and each item's `[OK]` / `[WARN]` / `[MISSING]` status.
- For each `[MISSING]` item, the skill or command that fixes it, in run order.

## Verification

- `check.sh` exits 0 and prints no `[MISSING]` line.

## Rules

### Always

- Report only; name the fix for every gap.
- Confirm only that a secret/variable's *name* is set.

### Never

- Never install, configure, write, or authenticate anything.
- Never print or log the contents of a GitHub secret or AWS credential. `gh secret list` doesn't
  expose values by design; the script relies on that rather than trying to read them.

## Known issues

- Credential check detail: the script accepts `DATABRICKS_CLIENT_ID` as a repo **variable** alone
  (federated, no secret), `DATABRICKS_CLIENT_ID` variable plus `DATABRICKS_CLIENT_SECRET` secret
  (OAuth M2M), or a `DATABRICKS_TOKEN` secret (PAT).

## References

- `${CLAUDE_SKILL_DIR}/check.sh` — execute: the read-only audit; prints `[OK]`/`[WARN]`/`[MISSING]`
  and exits non-zero on any required gap.
