---
name: manage-auth
description: Authenticates every local tool (AWS, Databricks, GitHub, and providers added later) from one gitignored accelerator/.env, preferring browser SSO over keys. Use when credentials are missing or invalid, the user asks to log in, switch workspace or profile, fill .env, or add an integration's credentials. Not for CI auth (use configure-github-oidc).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-code
  requires: [setup-local-env]
---

# Manage auth

## Goal

Make `bash ${CLAUDE_SKILL_DIR}/auth.sh check` pass for every provider active in
`accelerator/.env`, so all scripts authenticate from that one file. It logs in by browser where a
provider offers SSO and otherwise validates keys the user put in `.env`; it never handles a secret
in chat, and it does not touch CI auth, which is OIDC and needs no `.env`.

## When to use

### Use when

- `check-prerequisites` reports AWS, Databricks or GitHub not authenticated.
- The user asks to log in, re-authenticate, or check who they are logged in as.
- The user wants to switch the target workspace, account, or AWS profile.
- `.env` does not exist yet, or the user asks how to fill it.
- A new integration needs credentials (Jira, Slack, another cloud): add an adapter here.

### Do not use when

- GitHub Actions needs cloud access — use `configure-github-oidc` instead.
- The user wants a full readiness audit — use `check-prerequisites` instead.
- Tools are not installed yet — use `setup-local-env` instead.

## Inputs

### From the user

- **Method per provider** — `sso` or `key`. Default `sso` wherever the adapter lists it; choose
  `key` only when SSO is not available (for AWS: no IAM Identity Center).
- **Non-secret settings** — profile names, hosts, account ID, SSO start URL. Claude may write
  these with `auth.sh set`; never guess an account ID or host, confirm it.
- **Secrets, key method only** — typed by the user into `.env` in their own editor. Never in chat.

### From the repo

- `accelerator/.env` — the values; gitignored, chmod 600. Read only by `scripts/lib/env.sh`.
- `accelerator/.env.example` — every key, documented; the template for `.env`.
- `${CLAUDE_SKILL_DIR}/providers/*.sh` — one adapter per provider.
- `docs/auth-standard.md` — the adapter contract and rules.

### From upstream skills

- `check-prerequisites` — the failing authentication check that triggered this skill.

## Prerequisites

- [ ] `aws`, `databricks` and `gh` CLIs on `PATH` — established by `setup-local-env`.
- [ ] `accelerator/.env` exists with mode 600. If not, Step 1 creates it.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Create .env if missing
- [ ] Step 2: Choose a method per provider and fill settings
- [ ] Step 3: Log in
- [ ] Step 4: Add a provider (only for a new integration)
- [ ] Step 5: Validate
```

### Step 1: Create .env if missing

If `accelerator/.env` does not exist, run exactly:

```bash
cp .env.example .env && chmod 600 .env
```

Never read, print, or `cat` `.env`; `.claude/settings.json` denies it. Use
`bash ${CLAUDE_SKILL_DIR}/auth.sh status` to see which keys are set (secrets show only
`(set)`/`(unset)`).

### Step 2: Choose a method per provider and fill settings

A provider is active when `<NAME>_AUTH_METHOD` is set. For each one, confirm the method with the
user (default `sso`), then write each confirmed non-secret value:

```bash
bash ${CLAUDE_SKILL_DIR}/auth.sh set DATABRICKS_WORKSPACE_HOST https://dbc-xxxxxxxx-xxxx.cloud.databricks.com
```

`set` refuses secret keys. For a `key` method, tell the user which keys to fill in `.env`
themselves and where to get them:

- **AWS access keys** — Console: IAM > Users > Create user (no console access), attach a policy
  (`AdministratorAccess` is the workshop shortcut; scope it down later), then Security
  credentials > Create access key > Command Line Interface. The secret is shown once.
- **AWS SSO** instead needs IAM Identity Center enabled (free, also on a standalone account) and a
  user with a permission set; its start URL, region, account ID and role name go in `AWS_SSO_*`.
- **Databricks workspace token** — workspace UI: Settings > Developer > Access tokens.
- **Databricks account service principal** — Account Console: User management > Service
  principals > Generate secret.
- **GitHub token** — Settings > Developer settings > Fine-grained tokens.

### Step 3: Log in

Execute exactly:

```bash
bash ${CLAUDE_SKILL_DIR}/auth.sh login            # every active provider
bash ${CLAUDE_SKILL_DIR}/auth.sh login databricks # one provider
```

An already-authenticated provider is skipped. For `sso` it opens the browser: `aws sso login --profile <profile>`
(after writing the profile's `sso_start_url`, `sso_region`, `sso_account_id` and `sso_role_name`
into `~/.aws/config` from `.env`), `databricks auth
login` for the workspace and, when `DATABRICKS_ACCOUNT_ID` is set, the account, and `gh auth
login --web`. Browser login is safe to run directly: no secret passes through the script or
Claude. For `key` it only checks the keys are present and accepted.

### Step 4: Add a provider (only for a new integration)

Copy `${CLAUDE_SKILL_DIR}/providers/_template.sh` to `providers/<name>.sh`, rename its functions,
and implement `methods`, `keys`, `secrets_for`, `check` and `login_<method>` per
`docs/auth-standard.md`. List `sso` first if the service offers a browser login that leaves a
token in its own CLI cache. Add every key to `.env.example` under a new section, then run:

```bash
bash ${CLAUDE_SKILL_DIR}/auth.sh example-check
shellcheck -S warning ${CLAUDE_SKILL_DIR}/providers/<name>.sh
```

### Step 5: Validate

Run `bash ${CLAUDE_SKILL_DIR}/auth.sh check`. It exits 0 only when every active provider is
authenticated. A warning that a profile points at a different host than `.env` means a stale
profile: run `login` for that provider. A warning that a secret is set for a method that does not
use it means the user should blank it. Return to the failing step until `check` passes.

## Outputs

### Files changed

- `accelerator/.env` — non-secret settings written by `auth.sh set`; gitignored, never committed.
- `~/.aws/config` — the `AWS_PROFILE` profile's SSO settings (sso method only).
- `~/.databrickscfg` — workspace and account profiles written by `databricks auth login`.
- `providers/<name>.sh` and `.env.example` — committed, only when adding a provider.

### Report to the user

- Per provider: method and identity from `auth.sh check` (ARN, user and host, GitHub login).
- Any provider still failing, and the exact keys the user must fill in `.env` themselves.

## Verification

- `bash ${CLAUDE_SKILL_DIR}/auth.sh check` exits 0 and prints an identity for every active provider:
  `aws sts get-caller-identity` (ARN), `databricks current-user me` (workspace user), a count of
  account workspaces, `gh api user` (login).
- `git -C accelerator check-ignore .env` prints `.env`; `git ls-files .env` prints nothing.

## Rules

### Always

- Prefer `sso` for every provider that offers it; use `key` only where it does not.
- Read credentials only through `scripts/lib/env.sh`; every value comes from `.env`.
- Confirm account IDs, hosts and profile names with the user before `auth.sh set`.

### Never

- Never read, print, `cat`, grep or summarize `.env`, and never echo a secret value.
- Never ask the user to paste a secret into chat or type one into a command; secrets go into
  `.env` from the user's own editor.
- Never write a secret anywhere but `.env` (no `~/.aws/credentials`, no token in
  `~/.databrickscfg`).
- Never commit `.env` or relax its mode from 600.

## Known issues

- `gh auth login --web` waits for Enter before opening the browser. If it hangs when run by
  Claude, ask the user to run `! bash .claude/skills/manage-auth/auth.sh login github`.
- Browser-login tokens stay in each tool's own cache (`~/.aws/sso/cache`,
  `~/.databricks/token-cache.json`, the OS keychain for `gh`); they cannot move into `.env`, and
  `.env` only selects them.
- The interactive `aws configure` and `aws configure sso` prompts are no longer used: keys go in
  `.env`, and SSO settings are written from `.env`. An existing `sso_session`-style profile still
  works if `AWS_PROFILE` names it, but `login` writes the per-profile keys.
- Until scripts migrate to `scripts/lib/env.sh` (plan `docs/plans/auth-framework.md`, PR 2), some
  deploy scripts still read `aws_profile` and the Databricks profiles from
  `databricks/infrastructure/terraform.tfvars` and `$AWS_PROFILE` from the shell.

## References

- `${CLAUDE_SKILL_DIR}/auth.sh` — execute: `check`, `login`, `status`, `set`, `providers`,
  `example-check`.
- `${CLAUDE_SKILL_DIR}/providers/` — read: one adapter per provider; `_template.sh` for new ones.
- [`scripts/lib/env.sh`](../../../scripts/lib/env.sh) — read: the only `.env` loader.
- [`docs/auth-standard.md`](../../../docs/auth-standard.md) — read: contract and rules.
