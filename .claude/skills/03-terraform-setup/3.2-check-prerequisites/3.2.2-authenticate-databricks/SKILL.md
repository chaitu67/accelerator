---
name: authenticate-databricks
description: Authenticates the Databricks CLI and Terraform provider against the target workspace so a current-user check succeeds. Use when check-prerequisites reports Databricks credentials missing or invalid, or the user asks to log in to or authenticate with Databricks for this project. Not for AWS login (use authenticate-aws).
metadata:
  layer: foundation
  kind: bootstrap
  risk: read-only
  requires: [setup-local-env]
---

# Authenticate Databricks

## Goal

Get the Databricks CLI (and by extension the Terraform `databricks` provider) authenticated
against the target workspace so `databricks current-user me` succeeds (check 5 of
`check-prerequisites`). It runs only browser-based OAuth login and read-only identity checks;
generating or configuring a PAT is left to the user.

## When to use

### Use when

- `check-prerequisites` reports Databricks credentials missing or invalid.
- The user asks to log in to / authenticate with Databricks for this project.

### Do not use when

- AWS authentication is failing — use `authenticate-aws` instead.
- The user wants a full readiness audit — use `check-prerequisites` instead.

## Inputs

### From the user

- **Workspace host** — only if none is found in the repo or environment; needed for the login
  target. No default: confirm the workspace, never guess it.

### From the repo

- `databricks/infrastructure/terraform.tfvars` — `databricks_host`, used when neither
  `$DATABRICKS_HOST` nor `$TF_VAR_databricks_host` is set.

### From upstream skills

- `check-prerequisites` — the failing Databricks check that triggered this skill.

## Prerequisites

- [ ] `databricks` CLI on `PATH` — established by `setup-local-env`.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Run the authentication script
- [ ] Step 2: Let OAuth login complete in the browser
- [ ] Step 3: Hand the PAT fallback to the user
- [ ] Step 4: Validate
```

### Step 1: Run the authentication script

Execute exactly:

```
bash ${CLAUDE_SKILL_DIR}/authenticate.sh
```

It resolves the accelerator repo root itself, so it works from any cwd. It resolves the workspace
host in this order: `$DATABRICKS_HOST`, `$TF_VAR_databricks_host`, `databricks_host` in
`databricks/infrastructure/terraform.tfvars`. It first checks `databricks current-user me`; if
that already succeeds it reports the user and exits — skip to Step 4.

### Step 2: Let OAuth login complete in the browser

If a workspace host is known, the script attempts `databricks auth login --host <host>` (with
`--profile DEFAULT`, so the result is saved where `databricks_profile` expects it), which opens a
browser for OAuth (U2M) login. Safe to run directly: no token ever passes through the script or
Claude. On success go to Step 4.

### Step 3: Hand the PAT fallback to the user

If no host is known yet, or the OAuth login fails or is not supported for that workspace, the
script cannot proceed unattended and prints the fallback for the user:

1. Generate a personal access token in the Databricks workspace UI (User Settings > Developer >
   Access tokens).
2. Either `databricks configure --host <host> --token` (typed by the user in their own terminal)
   or `export TF_VAR_databricks_token=<token>`.

### Step 4: Validate

After any login or manual step, re-run this skill (or `check-prerequisites`) and confirm
`databricks current-user me` now succeeds before moving on. If it still fails, return to the step
that applies.

## Outputs

### Files changed

- `~/.databrickscfg` — the OAuth profile written by `databricks auth login`, or by
  `databricks configure` when the user runs it. Outside the repo; never committed.

### Report to the user

- The authenticated Databricks user and workspace host, or the PAT fallback commands for the user
  to run in their own terminal.

## Verification

- `databricks current-user me` returns the expected user for the intended workspace.

## Rules

### Always

- Leave generating or configuring a PAT for the user to do themselves.
- Confirm the target workspace host; never guess it.

### Never

- Never ask the user to paste a personal access token into chat, and never type one into a
  command — token entry only ever happens in the user's own terminal.
- Never run anything other than `databricks auth login` (browser-mediated OAuth) and read-only
  identity checks.

## Known issues

- None.

## References

- `${CLAUDE_SKILL_DIR}/authenticate.sh` — execute: identity check, OAuth login, and PAT fallback
  instructions.
