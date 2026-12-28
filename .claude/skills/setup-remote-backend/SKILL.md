---
name: setup-remote-backend
description: Moves the infra repo's Terraform state from local disk to a shared remote S3 backend with state locking, so a laptop and GitHub Actions runners use the same state safely. Use when the CI/CD audit reports local state still in use, or the user asks to set up remote Terraform state or a shared backend. Not for CI authentication (use configure-github-oidc).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-infra
  requires: [check-prerequisites]
---

# Set up the remote backend

## Goal

Create an S3 state bucket (and optionally a DynamoDB lock table) and migrate the
`<infra-repo>/infrastructure` Terraform project's state into it, so a GitHub Actions runner and a
laptop read and write one shared state. A runner has no access to a state file on someone's
laptop, and two independent local states would drift and corrupt each other's view of what is
deployed. It does not manage the bucket/table with Terraform, and it never deletes or repoints
an existing backend.

## When to use

### Use when

- `check-cicd-prerequisites` reports local state still in use.
- The user asks to set up remote Terraform state or a shared backend before enabling CI/CD.

### Do not use when

- CI needs AWS or Databricks credentials — use `configure-github-oidc` instead.
- The backend already has an active `backend "s3"` block pointing where the user wants — nothing to do.

## Inputs

### From the user

Ask (or default and confirm) rather than guess — a bucket name collision or wrong region is
annoying to unwind later.

- **State bucket name** — must be globally unique across all of S3. Suggest
  `<repo-name>-tfstate-<aws-account-id>` (unique without a random suffix, and legible as "the
  state bucket for this account") and confirm.
- **Locking method** — S3-native locking (default) or a DynamoDB lock table. Ask only if it's not
  obvious which they want:
  - **S3-native locking** (default): Terraform >= 1.10 supports native state locking directly in
    the S3 backend (`use_lockfile = true`, a conditional-write lock file in the same bucket) — one
    resource instead of two, no DynamoDB table. Requires Terraform >= 1.10 for *every* consumer —
    this laptop and every GitHub Actions run. Check `terraform version` locally first; CI gets a
    recent version by default via `hashicorp/setup-terraform`.
  - **DynamoDB lock table**: the older, more universally-compatible pattern (works on any
    Terraform >= 0.9). Pick it only if the user specifically wants to support an older pinned
    Terraform version somewhere in the pipeline.
- **Lock table name** — only if DynamoDB was chosen. Suggest `<repo-name>-tfstate-lock`; no
  uniqueness constraint beyond this AWS account/region.
- **AWS region** — default to the existing `aws_region` in `terraform.tfvars`.

### From the repo

- `<infra-repo>/infrastructure/terraform.tfvars` — `aws_region` default.
- `<infra-repo>/infrastructure/backend.tf` — current backend block (rewritten by Step 3).
- `<infra-repo>/infrastructure/versions.tf` — `required_version` constraint.

### From upstream skills

- None.

## Prerequisites

- [ ] `check-prerequisites` passes (AWS auth, `terraform.tfvars` present) — this skill only adds a
      backend on top of an already-working Terraform setup.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather and confirm details
- [ ] Step 2: Bootstrap the bucket (and lock table)
- [ ] Step 3: Migrate state
- [ ] Step 4: Align required_version
- [ ] Step 5: Validate
```

Bootstrap always runs before migrate.

### Step 1: Gather and confirm details

Collect every input above. Confirm the AWS account and region rather than guessing them.

### Step 2: Bootstrap the bucket (and lock table)

Execute:

```
bash ${CLAUDE_SKILL_DIR}/bootstrap.sh <bucket-name> <region> [lock-table-name]
```

Idempotent — creates the S3 bucket (versioning enabled, public access blocked, server-side
encryption on) only if it doesn't already exist. Omit `lock-table-name` for S3-native locking
(the default); pass it to also create a DynamoDB table (`LockID` string key, on-demand billing).
Uses plain `aws` CLI calls, not Terraform: this is the one piece of infrastructure that can't be
managed by the Terraform project it will back (the project needs the bucket to exist before it
can even initialize with this backend).

If a bucket/table with that name exists but isn't usable as a Terraform backend (e.g. wrong
region, versioning disabled), stop and ask rather than reconfiguring someone else's resource.

### Step 3: Migrate state

Execute:

```
bash ${CLAUDE_SKILL_DIR}/migrate.sh <bucket-name> <region> [lock-table-name]
```

- Rewrites `<infra-repo>/infrastructure/backend.tf` with an active `backend "s3"` block —
  `use_lockfile = true` if no lock table was given, `dynamodb_table = "<name>"` if one was.
  Refuses to run if the file already has a different active backend block. If `backend.tf`
  already has an active (uncommented) `backend "s3"` block, stop and ask before overwriting it.
- Runs `terraform init -migrate-state` inside `infrastructure/`, which prompts to confirm copying
  existing state into the new backend. **Show this prompt's output to the user** rather than
  silently answering it — it rewrites where the single source of truth for their deployed
  infrastructure lives.
- After a successful migrate, the pre-migration local `terraform.tfstate`/
  `terraform.tfstate.backup` files are left on disk (not deleted) — already gitignored, harmless
  to keep as a local fallback copy, but no longer authoritative.

### Step 4: Align required_version

`versions.tf`'s `required_version` must reflect the locking choice. S3-native locking needs
`>= 1.10.0` — raise it from `scaffold-infrastructure`'s `>= 1.5.0` default.
`check-prerequisites`'s CLI-version check reads the constraint from `versions.tf` directly, so it
stays correct automatically once this file is updated.

### Step 5: Validate

Run `check-cicd-prerequisites`; the remote-backend item must be `[OK]`. If not, fix and return to
the failing step.

## Outputs

### Files changed

- `<infra-repo>/infrastructure/backend.tf` — active `backend "s3"` block; committed.
- `<infra-repo>/infrastructure/versions.tf` — `required_version` raised for S3-native locking; committed.
- Local `terraform.tfstate`/`terraform.tfstate.backup` — left in place, gitignored, not authoritative.

### Report to the user

- Bucket name, region, locking method (and lock table name if any).
- The `terraform init -migrate-state` output they confirmed.
- That the bucket/table sit outside Terraform state and must be torn down manually if ever needed.

## Verification

- `backend.tf` contains the active `backend "s3"` block with the chosen bucket and locking setting.
- `check-cicd-prerequisites` reports the remote backend `[OK]`.
- `terraform init` in `infrastructure/` succeeds against the S3 backend without prompting to migrate again.

## Rules

### Always

- Confirm the AWS account, region and bucket name; never guess them.
- Show the migrate confirmation prompt to the user.
- Stop and ask before overwriting an existing active `backend "s3"` block.
- Real Terraform changes to infrastructure go through a PR and CI (`open-terraform-pr`); never
  `terraform apply` locally.

### Never

- Never delete an existing S3 bucket or DynamoDB table — only create one if the given name
  doesn't already exist.
- Never run `terraform init -migrate-state` with `-force-copy` or otherwise skip the confirmation
  prompt — migrating state needs a human to see and confirm it.
- Never silently repoint an already-configured backend at a different bucket/table.
- Never manage the bootstrap bucket/table from the `infrastructure/` project (chicken-and-egg:
  they hold its state). Tear them down manually via the AWS CLI/Console, never `terraform destroy`.
- Never use a real company's name in examples — the repos are public.

## Known issues

- Bootstrap resources (bucket, table) are deliberately excluded from the `infrastructure/`
  project's own state, so `terraform destroy` will not remove them.
- S3-native locking fails for any consumer on Terraform < 1.10; pin every consumer at or above
  1.10 or use the DynamoDB lock table.

## References

- `${CLAUDE_SKILL_DIR}/bootstrap.sh` — execute: idempotently creates the state bucket and optional
  DynamoDB lock table with the `aws` CLI.
- `${CLAUDE_SKILL_DIR}/migrate.sh` — execute: rewrites `backend.tf` and runs
  `terraform init -migrate-state`.
