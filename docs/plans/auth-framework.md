# Plan: one auth framework, one .env

Agreed 2026-12-28. Standard: [`docs/auth-standard.md`](../auth-standard.md).

## Decision

- One skill, `manage-auth`, with one adapter per provider (`providers/<name>.sh`), instead of a
  skill per provider. A new integration (Jira, Slack) is one adapter plus `.env.example` lines.
- One gitignored `accelerator/.env` holds every local auth choice (method, profile, host,
  account) and, for `key` methods only, the secret itself.
- `sso` (browser login) is preferred wherever the tool offers it; `key` only where it does not.
- Browser-login tokens stay in each tool's cache; `.env` selects them.
- Claude never reads `.env` (settings deny rule); secrets never pass through chat.
- CI unchanged: OIDC, no `.env`.

## PRs

1. **Framework** — `scripts/lib/env.sh`, `.env.example`, `.gitignore`, deny rule, `manage-auth`
   with aws/databricks/github adapters, this plan and the standard. Replaces `authenticate-aws`
   and `authenticate-databricks`; references renamed. CI: shellcheck covers adapters and the
   loader; `auth.sh example-check` runs.
2. **Migrate consumers** (done: `scripts/lib/auth.sh`) — `check-prerequisites`, `check-cicd-prerequisites`, the four
   `deploy.sh`, the `configure-github-oidc` scripts, `open-pr.sh`, `scaffold-infrastructure`
   `init.sh` source `env.sh`. Deploy scripts pass `TF_VAR_aws_profile`,
   `TF_VAR_databricks_profile`, `TF_VAR_databricks_account_profile` (or the key-method
   equivalents) from `.env`. In AWS key mode, no profile is passed.
3. **Enforce** (done) — `lint_skills.py` fails a skill script that reads `~/.aws/credentials` or
   `~/.databrickscfg` or hardcodes a profile; `audit-repo-security` checks `.env` is ignored and
   untracked.
4. **databricks repo** (done; also scaffold-infrastructure) — drop `aws_profile`, `databricks_profile`, `databricks_account_profile`
   from `terraform.tfvars.example`.
5. **Local, not a PR** — fill `.env` with the user, run `auth.sh check`, remove the dead
   `DEFAULT` and `WORKSHOP` profiles from `~/.databrickscfg`. AWS stays on `key` until IAM
   Identity Center is enabled; then switch `AWS_AUTH_METHOD=sso`.
