---
name: authenticate-aws
description: Authenticates the AWS CLI so caller-identity checks succeed for the profile the databricks infrastructure Terraform project uses. Use when check-prerequisites reports AWS credentials missing or invalid, or the user asks to log in to or authenticate with AWS for this project. Not for Databricks login (use authenticate-databricks).
metadata:
  layer: foundation
  kind: bootstrap
  risk: read-only
  requires: [setup-local-env]
---

# Authenticate AWS

## Goal

Get `aws sts get-caller-identity` to succeed for the profile this deployment uses (check 4 of
`check-prerequisites`). It runs only `aws sso login` and read-only identity checks; anything
needing typed keys or an interactive wizard is handed back to the user.

## When to use

### Use when

- `check-prerequisites` reports AWS credentials missing or invalid.
- The user asks to log in to / authenticate with AWS for this project.

### Do not use when

- Databricks authentication is failing — use `authenticate-databricks` instead.
- The user wants a full readiness audit — use `check-prerequisites` instead.

## Inputs

### From the user

- **SSO or static keys** — only if the script falls through to the manual step; needed to relay
  the right path. Default: static IAM access keys for a standalone account (see Step 3).

### From the repo

- `databricks/infrastructure/terraform.tfvars` — `aws_profile`, used when `$AWS_PROFILE` is unset.
- `~/.aws/config` — whether the profile has an `sso_start_url`/`sso_session` entry.

### From upstream skills

- `check-prerequisites` — the failing AWS check that triggered this skill.

## Prerequisites

- [ ] `aws` CLI on `PATH` — established by `setup-local-env`.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Run the authentication script
- [ ] Step 2: Let SSO login complete in the browser
- [ ] Step 3: Hand the manual path to the user
- [ ] Step 4: Validate
```

### Step 1: Run the authentication script

Execute exactly:

```
bash ${CLAUDE_SKILL_DIR}/authenticate.sh
```

It resolves the accelerator repo root itself, so it works from any cwd. It picks the profile in
this order: `$AWS_PROFILE`, `aws_profile` in `databricks/infrastructure/terraform.tfvars`, else
`default`. It first checks `aws sts get-caller-identity`; if that already succeeds it reports the
identity and exits — skip to Step 4.

### Step 2: Let SSO login complete in the browser

If the profile is configured for SSO (an `sso_start_url`/`sso_session` entry in `~/.aws/config`),
the script runs `aws sso login --profile <profile>`, which opens a browser for the user to
complete login. This is safe to run directly: the browser step never exposes a secret to the
script or to Claude. Then go to Step 4.

### Step 3: Hand the manual path to the user

Otherwise the script cannot proceed unattended: `aws configure` and `aws configure sso` are
interactive wizards (typed access keys, or an SSO account/role picker) that need a real terminal.
It prints both paths — SSO and static keys — with the pre-setup each needs, and stops.

The script cannot detect which applies before authentication exists, so do not relay both
uncritically. If unclear, ask the user directly (e.g. "does your AWS account belong to an AWS
Organization with SSO/Identity Center set up, or is this a standalone account?") rather than
guessing.

- **SSO (IAM Identity Center)** applies only if the account is part of an AWS Organization with
  Identity Center already enabled and the user has been granted access to an account/permission
  set there — admin-side setup a standalone account does not have by default. If the user is on a
  standalone account / not using AWS Organizations, go straight to static keys instead of asking
  them to try `aws configure sso` first.
- **Static IAM access keys** — the standard, simpler path for a single standalone account.
  One-time pre-setup in the AWS Console, before `aws configure` has anything to enter:
  1. **IAM → Users → Create user** — programmatic/CLI use, no console access needed.
  2. Attach a permissions policy — `AdministratorAccess` is simplest to unblock a workshop/test
     deployment; scope it down later once the exact Terraform-required permissions are known.
  3. Open the new user → **Security credentials** tab → **Create access key** → use case
     **Command Line Interface (CLI)** → copy the Access Key ID and Secret Access Key. The secret
     is shown once; it goes straight into the user's own terminal, never into chat.

The user then runs `aws configure` or `aws configure sso` themselves.

### Step 4: Validate

After any login or manual step, re-run this skill (or `check-prerequisites`) and confirm
`aws sts get-caller-identity` now succeeds before moving on. If it still fails, return to the
step that applies.

## Outputs

### Files changed

- None by this skill. `aws sso login` refreshes the user's SSO token cache; `aws configure` run by
  the user writes `~/.aws/` itself.

### Report to the user

- The authenticated identity (account/ARN) and profile, or the manual path that applies and the
  exact command for the user to run in their own terminal.

## Verification

- `aws sts get-caller-identity` (for the resolved profile) returns the expected account/ARN.

## Rules

### Always

- Leave `aws configure` / `aws configure sso` for the user to run themselves.
- Confirm which path (SSO or static keys) applies before recommending one.

### Never

- Never ask the user for, type, or echo an AWS access key or secret key — those only ever go
  directly from the user's terminal into the `aws` CLI's own prompts.
- Never run anything other than `aws sso login` (browser-mediated, no secret in transit here) and
  read-only identity checks.

## Known issues

- SSO vs static keys cannot be detected before authentication exists (chicken-and-egg), so the
  script prints both paths every time it falls through to the manual step; Step 3 says how to
  choose.

## References

- `${CLAUDE_SKILL_DIR}/authenticate.sh` — execute: identity check, SSO login, and manual-path
  instructions.
