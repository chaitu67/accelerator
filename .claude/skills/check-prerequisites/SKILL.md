---
name: check-prerequisites
description: Audits, read-only, everything needed to run terraform init, plan and apply against the databricks infrastructure project, and hands off to the matching skill for each gap. Use when the user asks what is needed to deploy Databricks infrastructure via Terraform, or before running terraform commands. Not for CI/CD readiness (use check-cicd-prerequisites).
metadata:
  layer: foundation
  kind: bootstrap
  risk: read-only
  requires: []
---

# Check Terraform prerequisites

## Goal

Answer "am I actually ready to run terraform against `databricks/infrastructure/`?" in one
read-only pass over every prerequisite, naming the exact fix (usually another skill) for each
gap. It installs, configures and writes nothing itself; authentication gaps are handed to
`authenticate-aws` / `authenticate-databricks`.

## When to use

### Use when

- The user asks what is needed to deploy Databricks infrastructure via Terraform.
- Before running `terraform init`/`plan`/`apply`, to confirm the environment is ready.
- After `authenticate-aws` or `authenticate-databricks` finishes, to confirm the gap is closed.

### Do not use when

- The scaffold does not exist yet and the user asked to create it — use
  `scaffold-infrastructure` instead.
- The question is whether GitHub CI/CD can run Terraform — use `check-cicd-prerequisites`
  instead.

## Inputs

### From the user

- None.

### From the repo

- Sibling `databricks` repo and its `infrastructure/` directory.
- `databricks/infrastructure/versions.tf` — the Terraform `required_version` constraint
  (`>= 1.5.0` as scaffolded).
- `databricks/infrastructure/terraform.tfvars` — presence, and `databricks_host` as a fallback
  credential signal.

### From upstream skills

- None.

## Prerequisites

- [ ] Working directory is inside the `accelerator` repo (the script resolves its root via
  `git rev-parse --show-toplevel`).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Run the prerequisite check
- [ ] Step 2: Hand off each gap to its fix
- [ ] Step 3: Validate
```

### Step 1: Run the prerequisite check

Execute exactly:

```
bash ${CLAUDE_SKILL_DIR}/check.sh
```

It works from any cwd, prints `[OK]` / `[WARN]` / `[MISSING]` per item, and exits non-zero if
anything required is missing. It checks, in order:

1. **Sibling `databricks` repo** cloned next to `accelerator`.
2. **`infrastructure/` Terraform scaffold** exists inside it.
3. **CLI tools** on `PATH`: `terraform`, `aws`, `databricks` — plus that the installed Terraform
   version satisfies the `required_version` constraint in `versions.tf` (`>= 1.5.0` as scaffolded).
4. **AWS credentials** — `aws sts get-caller-identity` succeeds for the profile Terraform will use:
   `$AWS_PROFILE`, else `aws_profile` in `terraform.tfvars`, else `default` (the same order as
   `authenticate-aws`); reports the account, ARN and profile.
5. **Databricks credentials** — `databricks current-user me` succeeds (falls back to checking for
   host/token material if the CLI itself is not installed yet).
6. **`terraform.tfvars`** present — a `[WARN]`, not `[MISSING]`: every variable it sets has a
   default or a fallback (`aws_region` defaults to `us-east-1`, profiles to the ambient ones), and
   CI never reads it. Copy it from `terraform.tfvars.example` when the defaults are wrong for this
   machine.

### Step 2: Hand off each gap to its fix

Each `[MISSING]` line names its fix:

- Repo missing → run `clone-sibling-repos`.
- Scaffold missing → run `scaffold-infrastructure`.
- CLI tool missing → run `setup-local-env`.
- AWS not authenticated (check 4) → hand off to `authenticate-aws` immediately (its script is
  `authenticate.sh`); it gets `aws sts get-caller-identity` passing.
- Databricks not authenticated (check 5) → hand off to `authenticate-databricks` immediately (its
  script is `authenticate.sh`); it gets `databricks current-user me` passing.

For the two authentication checks, run the sub-skill rather than just reporting the gap: it does
what can be done unattended (browser-based SSO/OAuth login) and hands back the exact manual
command for anything that needs a human typing a secret.

### Step 3: Validate

Once a sub-skill or fix finishes, re-run `check.sh` (Step 1). Repeat Step 2 for anything still
`[MISSING]`. Proceed to `terraform init`/`plan`/`apply` only when it reports all required
prerequisites in place.

## Outputs

### Files changed

- None.

### Report to the user

- Each check's `[OK]` / `[WARN]` / `[MISSING]` result, with the authenticated AWS account/ARN.
- For each gap: the fix skill run or still to run, and any manual command the user must type
  themselves.

## Verification

- `check.sh` exits 0 and prints that all required prerequisites are in place.

## Rules

### Always

- Name the exact fix for every gap; delegate authentication gaps to `authenticate-aws` /
  `authenticate-databricks`.
- Leave credential setup that needs typed secrets (`aws configure`,
  `databricks configure --token`, generating a Databricks PAT) to the user to run themselves in
  their own terminal — see the sub-skills' own rules.

### Never

- Never install, configure, or write anything — read-only.
- Never print or log a Databricks token or AWS secret; only confirm authentication and, for AWS,
  the resulting identity (account/ARN), which is not secret.

## Known issues

- `setup-remote-backend` raises the `versions.tf` constraint (1.5.0 → 1.10.0) when it switches to
  S3-native locking; `check.sh` reads the constraint from the file rather than hardcoding it.

## References

- `${CLAUDE_SKILL_DIR}/check.sh` — execute: the read-only prerequisite audit.
- `authenticate-aws` (`authenticate-aws/`) — sub-skill: AWS CLI authentication.
- `authenticate-databricks` (`authenticate-databricks/`) — sub-skill: Databricks CLI
  authentication.
