# Auth standard

Every credential and auth setting the accelerator uses locally comes from one file:
`accelerator/.env`. One skill, `manage-auth`, logs in to every provider through one adapter per
provider. CI is out of scope: GitHub Actions authenticates with OIDC and has no `.env`.

## 1. The file

| File | Committed | Holds |
|---|---|---|
| `.env.example` | yes | every key, documented, no values |
| `.env` | never (gitignored, mode 600) | the values |

- Format: `KEY=VALUE`, one per line; `#` comments; optional `export `; optional quotes. An
  unquoted value ends at ` #`.
- Parsed, never executed (`scripts/lib/env.sh`): no `eval`, no expansion.
- Empty means unset; blanks in `.env.example` never clear anything.
- Locally `.env` wins over the shell, with a warning naming the key.
- The loader refuses a `.env` that git tracks or that is not mode 600/400.
- `.env` also holds non-auth config keys that say which repos the skills work against:
  `INFRA_REPO_URL` / `INFRA_REPO_DIR` and `DATASETS_REPO_URL` / `DATASETS_REPO_DIR`. Scripts read
  them only through `scripts/lib/repos.sh` (or `infra.sh`); `manage-auth/auth.sh set` accepts
  them and `status` shows them.

## 2. Methods

Every provider declares its methods in preference order. `sso` comes first wherever the tool has
a browser login:

| Method | How | What `.env` holds |
|---|---|---|
| `sso` | browser login; the tool caches the token itself | which profile/host/account to use |
| `key` | static credential | the credential itself (secret) |

Browser-login tokens stay in each tool's own cache; `.env` only selects them. `key` is used only
where `sso` is not available.

Databricks before the first workspace: leave `DATABRICKS_WORKSPACE_HOST` blank. `check` and
`login` then cover the account only, and Terraform gets no workspace `-var` flags. At least one of
`DATABRICKS_ACCOUNT_ID` and `DATABRICKS_WORKSPACE_HOST` must be set.

| Provider | sso | key |
|---|---|---|
| aws | IAM Identity Center, `aws sso login` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` |
| databricks | `databricks auth login`, workspace and account | `DATABRICKS_WORKSPACE_TOKEN`; account service principal `DATABRICKS_ACCOUNT_CLIENT_ID/SECRET` |
| github | `gh auth login --web` | `GH_TOKEN` |

## 3. Adapter contract

One file per provider: `.claude/skills/manage-auth/providers/<name>.sh`, sourced by `auth.sh`.
Files starting with `_` are skipped (`_template.sh`). Functions, all prefixed `<name>_`:

| Function | Returns |
|---|---|
| `methods` | methods, space-separated, preferred first |
| `keys` | one `KEY kind` per line; kind `config` or `secret` |
| `secrets_for M` | the secret keys method `M` uses |
| `check M` | exit 0 if authenticated; prints the identity, never a secret |
| `login_<method>` | one per method |

A provider is active when `<NAME>_AUTH_METHOD` is set in `.env`. Its keys are prefixed with
`<NAME>_` unless the tool already reads a standard variable that is safe to export globally
(`AWS_PROFILE`, `GH_TOKEN`). Avoid names a tool reads on its own when exporting them would
collide with a profile or another credential: Databricks uses `DATABRICKS_WORKSPACE_*` and
`DATABRICKS_ACCOUNT_*`, never `DATABRICKS_HOST`/`DATABRICKS_TOKEN`, and callers map them per call.

Adding a provider: copy `_template.sh`, implement it, add its keys to `.env.example`, run
`auth.sh example-check` (also run in CI).

## 4. Consumer scripts

Skill scripts that need an identity source `scripts/lib/auth.sh` (which sources `env.sh`):

| Function | Does |
|---|---|
| `auth_init` | loads `.env`; fails pointing at `manage-auth` |
| `auth_ensure P...` | `manage-auth check P`, else `login P` (browser for sso) |
| `auth_check_account_id ID` | `.env`'s `DATABRICKS_ACCOUNT_ID` must equal the repo's account |
| `auth_terraform_vars` | hands `.env` profiles/host to `terraform plan` as `-var` flags via `TF_CLI_ARGS_plan` |

`-var` is used, not `TF_VAR_*`, because Terraform lets `terraform.tfvars` override `TF_VAR_*`; a
stale profile there would otherwise win. `terraform apply tfplan` reuses the plan's values. Only
non-secret values travel as flags. Plain `aws` and `gh` calls need nothing more: `auth_init`
exports the variables they read themselves (`AWS_PROFILE`, access keys, `GH_TOKEN`).

## 5. Rules

Rules 1 and the login rule are enforced by `scripts/lint_skills.py` on every skill script except
`manage-auth` (which owns the tools' config) and `setup-local-env` (installs only). Comments,
`echo`/`printf` text and heredoc bodies are not checked. A script fails if it:

- reads `~/.databrickscfg`, `~/.aws/credentials` or `~/.aws/config`;
- passes a literal profile (`--profile ACCOUNT`, `-p DEFAULT`, `--profile default`) or sets
  `AWS_PROFILE=` to a literal;
- greps `aws_profile`/`databricks_profile`/`databricks_account_profile` out of a tfvars file;
- runs `gh auth login|status`, `databricks auth login`, `aws sso login` or `aws configure`;
- calls `aws`, `databricks` or `gh` without sourcing `scripts/lib/auth.sh`.

`audit-repo-security` reports tracked `.env` files, whether `.env` is gitignored, and its mode.


1. Scripts read credentials and auth settings only through `scripts/lib/env.sh`. No script reads
   `~/.aws/credentials` or `~/.databrickscfg` directly or hardcodes a profile name (adapters
   excepted: they own their tool's config).
2. Secrets exist only in `.env`. Nothing writes a secret to `~/.aws/credentials`,
   `~/.databrickscfg`, a tfvars file, or a log.
3. Claude never reads `.env`: `.claude/settings.json` denies `Read(**/.env)` and `Edit(**/.env)`.
   Claude writes non-secret keys with `auth.sh set`, which refuses secrets.
4. Secrets never pass through chat. The user types them into `.env` in their own editor.
5. CI keeps OIDC. Nothing in `.github/workflows` reads `.env`.

## 6. Dev containers

A target repo's dev container (`scaffold-devcontainer`) is a separate machine with its own
login, never a window onto the laptop's:

- Nothing from the host's credential files is mounted: no `~/.databrickscfg`, `~/.aws`, keychain
  or `accelerator/.env`. `make check` needs no credentials at all.
- Databricks: `make login HOST=...` (or `ACCOUNT_ID=...` for the account console), run on the
  host, starts a short-lived container from the dev container's image that runs
  `databricks auth login` (`.devcontainer/databricks-login.sh`, the containers' own adapter). It
  alone publishes host `127.0.0.1:8020`, the CLI's fixed OAuth callback, and only while it runs,
  so every dev container can run at once. The token lands in the `dbx-dev-databricks` Docker
  volume, which every repo's dev container mounts (`DATABRICKS_CONFIG_FILE` points there): one
  login serves them all and survives rebuilds.
- AWS (infra container): `make login-aws AWS_PROFILE=...`, run inside the container, signs in to
  IAM Identity Center by device code (`.devcontainer/aws-login.sh`), so no port is needed. The
  profile and its token live in the `dbx-dev-aws` volume. Use the same profile name as
  `AWS_PROFILE` in `.env`.
- Rules 2 to 4 hold unchanged: no secret is written to the repo or a log, and none passes through
  chat. GitHub stays on the host: pull requests are opened from there, not from a container.
