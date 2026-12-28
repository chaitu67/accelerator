---
name: scaffold-infrastructure
description: Creates, or reuses if present, the Terraform project in the infra repo, scaffolded for deploying Databricks infrastructure on AWS. Use when the user asks to set up, initialize, or scaffold Databricks infrastructure-as-code, or before adding Terraform resources for Databricks. Not for checking the environment can run it (use check-prerequisites).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-code
  requires: [clone-sibling-repos]
---

# Scaffold the infrastructure Terraform project

## Goal

Create `<infra-repo>/infrastructure/` as a Terraform project scaffold (provider config, variables,
empty main/outputs) inside the infra repo, only if it does not already exist; an
existing one is reused untouched. It never runs `terraform init`/`plan`/`apply` and creates no
cloud resources.

## When to use

### Use when

- The user asks to set up, initialize, or scaffold Databricks infrastructure-as-code.
- Terraform resources for Databricks are about to be added to the infra repo and
  `infrastructure/` does not exist yet.
- `check-prerequisites` reports the scaffold missing.

### Do not use when

- The scaffold exists and the question is whether terraform can run against it — use
  `check-prerequisites` instead.
- The user wants real Databricks/AWS infrastructure created — that is a later deployment skill
  (for example `create-workspace`), run after CI/CD is set up.
- The `accelerator` repo's own tooling needs setting up — use `setup-local-env` instead.
- A new user has no infra repo at all — use `bootstrap-infra-repo`, which runs this scaffold too.

## Inputs

### From the user

- None.

### From the repo

- The infra repo as a sibling of `accelerator` (same parent directory), located by the
  script from the accelerator repo root (`git rev-parse --show-toplevel`).

### From upstream skills

- `clone-sibling-repos` — the cloned infra repo.

## Prerequisites

- [ ] The infra repo is cloned next to `accelerator` — established by `clone-sibling-repos`.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Run the scaffold script
- [ ] Step 2: Validate the scaffold
```

### Step 1: Run the scaffold script

Execute exactly:

```
bash ${CLAUDE_SKILL_DIR}/init.sh
```

It resolves the accelerator repo root itself (via `git rev-parse --show-toplevel`), so it works
from any cwd.

- infra repo missing: the script errors out with instructions to run `clone-sibling-repos`
  first. Run that skill, then rerun this step.
- `infrastructure/` already exists: the script leaves it completely untouched, reports the
  existing path, and exits. This is a no-op; go to Step 2.
- Otherwise it creates the files listed under Outputs.

### Step 2: Validate the scaffold

Confirm `<infra-repo>/infrastructure/` contains every file listed under Outputs. If any is missing
on a fresh scaffold, report it; do not hand-write or regenerate the scaffold.

## Outputs

### Files changed

Created in `<infra-repo>/infrastructure/` only when the directory did not exist:

- `versions.tf` — Terraform version constraint plus required providers: `databricks/databricks`
  and `hashicorp/aws`.
- `providers.tf` — AWS and Databricks provider blocks, configured from variables.
- `variables.tf` — `aws_region`, plus the local-auth inputs `aws_profile`, `databricks_profile`
  (default `"DEFAULT"`) and `databricks_host`, which the deploy scripts set from `accelerator/.env` via `-var`
  (`manage-auth`; never in a tfvars file), and `databricks_token` (default `null`).
- `main.tf` / `outputs.tf` — empty, for later skills to add resources/outputs to.
- `backend.tf` — commented-out S3 remote backend example. State is local for now; when ready to
  move to a remote backend, fill in the values and run `terraform init -migrate-state`.
- `terraform.tfvars.example` — optional non-auth overrides (`aws_region`); says auth lives in `.env`.
- `.gitignore` — standard Terraform ignores (state files, `.terraform/`, `terraform.tfvars`).

### Report to the user

- The `infrastructure/` path, and whether it was created or reused as-is.
- Next step: run `manage-auth` to create and fill `accelerator/.env`, then `check-prerequisites`.
  `terraform.tfvars` is optional (only to override `aws_region`).

## Verification

- `ls <infra-repo>/infrastructure/` shows `versions.tf`, `providers.tf`, `variables.tf`, `main.tf`,
  `outputs.tf`, `backend.tf`, `terraform.tfvars.example`, `.gitignore`.
- `<infra-repo>/infrastructure/.gitignore` lists `terraform.tfvars`.

## Rules

### Always

- Target AWS specifically (the project already provisions boto3 and the AWS CLI via
  `setup-local-env`); the scaffold is not cloud-agnostic.
- Leave applying infrastructure to a separate, deliberate action the user takes.

### Never

- Never overwrite, delete, or regenerate an existing `infrastructure/` directory.
- Never run `terraform init`/`plan`/`apply` — scaffolding only.
- Never commit secrets: `databricks_token` has no default and `terraform.tfvars` is gitignored.

## Known issues

- None.

## References

- `${CLAUDE_SKILL_DIR}/init.sh` — execute: the idempotent scaffold script; read it for the exact
  file contents it writes.
