---
name: bootstrap-datasets-repo
description: Creates the standard-datasets repo with its Asset Bundle, generic contract-driven loader, tests and CI, and gives its CI a least-privilege Databricks identity. Use when a user wants to start onboarding standard datasets and has no standard-datasets repo yet, or asks to create or bootstrap it. Not for writing contracts (use draft-data-contract) or the infra repo (use bootstrap-infra-repo).
metadata:
  layer: data
  kind: bootstrap
  risk: writes-infra
  requires: [setup-local-env, manage-auth, bootstrap-infra-repo, setup-landing-zone, configure-github-oidc, configure-github-repo, open-terraform-pr]
---

# Bootstrap datasets repo

## Goal

The user ends with a standard-datasets repo on GitHub, recorded as `DATASETS_REPO_URL` in
`accelerator/.env`, checked out next to the accelerator, and holding the bundle, the generic
loader, tests and CI from [`docs/dataset-standard.md`](../../../docs/dataset-standard.md). Its CI
signs in to Databricks as its own service principal: a workspace user, never an admin. It writes
no contract and deploys no job; `draft-data-contract` and `deploy-data-contract` do that.

## When to use

### Use when

- The user wants to onboard standard (file-loaded) datasets and has no standard-datasets repo.
- The user asks to create, set up or bootstrap the standard-datasets repo.
- The repo exists but is empty, and the user wants the framework files in it.

### Do not use when

- The user wants to describe a landed file as a contract — use `draft-data-contract`.
- The domain has no catalog or landing volume yet — use `setup-landing-zone` first.
- The user wants an infra (Terraform) repo — use `bootstrap-infra-repo`.

## Inputs

### From the user

- **GitHub owner** — default: the logged-in user (`gh api user --jq .login`); confirm it.
- **Repo name** — default `<infra repo name>-standard-datasets`, the name `scripts/lib/repos.sh`
  resolves without any setting. Confirm it.
- **Visibility** — private by default. A private repo needs a paid GitHub plan for the
  environment reviewer and branch protection; say so if they pick private.
- **Dev workspace** — the workspace CI validates and deploys `dev` against. Default:
  `DATABRICKS_WORKSPACE_HOST` in `.env`, and its key in `serverless_workspaces.auto.tfvars`.

### From the repo

- `.claude/skills/bootstrap-datasets-repo/templates/datasets/` — every file the repo starts with.
- `docs/dataset-standard.md`, `docs/naming-conventions.md`, `tool-versions` — copied into the
  repo; the drift check keeps them identical. CI reads the Python, Java and Databricks CLI pins
  from `tool-versions`, and installs Python packages only from the hashed lock
  `requirements-dev.txt` (compiled from `pyproject.toml`'s `dev` and `spark` extras).
- `<infra-repo>/infrastructure/serverless_workspaces.auto.tfvars` — where the CI identity gets
  workspace access.

### From upstream skills

- `bootstrap-infra-repo` — the infra repo, whose name sets the default repo name.
- `setup-landing-zone` — the domain catalog and landing volume the loader reads.
- `configure-github-oidc` — `setup-databricks-federation.sh`, reused with `--purpose bundle`.
- `configure-github-repo` — `configure.sh`, reused with `--required-check validate`.

## Prerequisites

- [ ] `setup-local-env` done: `gh`, `databricks`, `python3`, `terraform` on PATH.
- [ ] GitHub and account-level Databricks logins work (`manage-auth`); the account login must be
      an account admin, because it creates a service principal and federation policies.
- [ ] The infra repo exists and its CI applies Terraform (`bootstrap-infra-repo`, CI/CD skills).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Create and clone the repo
- [ ] Step 2: Populate it
- [ ] Step 3: Publish the first commit
- [ ] Step 4: Create the CI identity
- [ ] Step 5: Give the CI identity workspace access
- [ ] Step 6: Protect main
- [ ] Step 7: Validate
```

### Step 1: Create and clone the repo

Confirm the inputs, then run:

```
bash ${CLAUDE_SKILL_DIR}/bootstrap.sh create OWNER/NAME [--public]
```

Reuses an existing GitHub repo, sets `DATASETS_REPO_URL` in `.env` (through `manage-auth`), and
clones next to the accelerator (or into `DATASETS_REPO_DIR`).

### Step 2: Populate it

```
bash ${CLAUDE_SKILL_DIR}/bootstrap.sh populate [--owner LOGIN]
```

Offline and idempotent: copies `templates/datasets/`, the two shared docs and a CODEOWNERS file,
never overwriting a file. Then compiles the Python and runs the unit tests (needs `pyyaml` and
`pytest`; they are skipped with a note when missing, since CI runs them). Stop if they fail.

### Step 3: Publish the first commit

```
bash ${CLAUDE_SKILL_DIR}/bootstrap.sh publish
```

Commits and pushes `main` (refusing `.env` and bundle state), then creates the `dev` GitHub
environment, which has no reviewer and deploys from protected branches only.

### Step 4: Create the CI identity

Run once per environment the repo deploys from. The service principal and its pull-request
policies are created on the first run and reused after that:

```
bash .claude/skills/configure-github-oidc/setup-databricks-federation.sh OWNER/NAME - dev --purpose bundle
bash .claude/skills/configure-github-oidc/setup-databricks-federation.sh OWNER/NAME - production --purpose bundle
```

This creates `github-actions-<repo>-bundle` with federation policies for `pull_request`,
`environment:dev` and `environment:production`, and sets the `DATABRICKS_CLIENT_ID` repo
variable. Never pass `--grant-account-admin`: this identity deploys bundles and needs no account
role. Then set the repo variable `DATABRICKS_HOST` to the dev workspace URL:
`gh variable set DATABRICKS_HOST --repo OWNER/NAME --body <url>`.

### Step 5: Give the CI identity workspace access

In the infra repo, add the application ID from Step 4 to the dev workspace entry's
`user_service_principals` in `serverless_workspaces.auto.tfvars`. That is USER, never
`admin_service_principals`. Open a PR with `open-terraform-pr`. The plan must show exactly one
`databricks_mws_permission_assignment` to add, with no destroy. Merge, approve the apply, and
check it finishes.

Then, in a second PR, add the same application ID to `entitlements.auto.tfvars`
(`manage-catalog-access`; `workspace_access = true` only). Where the workspace's `users` group
carries no default entitlements, workspace access alone gets a 403 from every workspace API. The
plan must show one `databricks_entitlements` to add.

Data access is separate. Before the first deploy, `deploy-data-contract` puts the identity in the
domain's `acl_<env>_<domain>_writer` group.

### Step 6: Protect main

```
bash .claude/skills/configure-github-repo/configure.sh OWNER/NAME --required-check validate
```

This adds the `production` environment with a required reviewer, branch protection on `main`
with `validate` required, and deletes head branches after merge.

### Step 7: Validate

Open a throwaway PR (e.g. a README typo fix) and confirm the `validate` check passes, including
the `Bundle validate (dev)` step. If that step fails with a permission error, Step 5 is not
applied yet. Then run the drift check, which must report no drift for the datasets repo:

```
python3 scripts/check_template_drift.py
```

## Outputs

### Files changed

- `accelerator/.env` — `DATASETS_REPO_URL` (not a secret).
- The new repo: `databricks.yml`, `pyproject.toml`, `src/`, `scripts/`, `tests/`,
  `.github/workflows/{validate,deploy}.yml`, `.github/CODEOWNERS`, `datasets/` (one folder per
  dataset, empty at first), `templates/dataset/`, `docs/`, `tool-versions`,
  `requirements-dev.txt`, and the dev container (`.devcontainer/`, `Makefile`, written by
  `scaffold-devcontainer`'s scaffold step); committed.
- `<infra-repo>/infrastructure/serverless_workspaces.auto.tfvars` — `user_service_principals`
  entry; committed through a PR.

### Report to the user

- The repo URL, and the service principal's name and application ID.
- The infra PR link, with its plan summary and any destroys on their own line.
- The `validate` check result on the test PR.
- What comes next: `draft-data-contract` for the first landed file.

## Verification

- `gh api repos/OWNER/NAME/branches/main/protection --jq .required_status_checks.contexts`
  includes `validate`.
- `gh variable list --repo OWNER/NAME` shows `DATABRICKS_CLIENT_ID` and `DATABRICKS_HOST`.
- The account API shows the service principal holds USER, not ADMIN, on the dev workspace:
  `databricks account workspace-assignment list <workspace-id>`.
- The test PR's `validate` run log shows `Validation OK!` from `bundle validate -t dev`.

## Rules

### Always

- Give the datasets CI identity workspace USER through Terraform (`user_service_principals`), in
  its own infra PR.
- Keep workspace hosts out of the repo; they come from CI variables and `.env`.
- Run the federation script once per deploy environment (`dev`, `production`).

### Never

- Pass `--grant-account-admin`, or list this identity in `admin_service_principals`.
- Overwrite a file that already exists in the datasets repo; template updates arrive as a PR.
- Deploy the shared `dev` or `prod` targets from a laptop; locally, use `personal`.

## Known issues

- **First load needs data access.** Workspace access alone does not let the identity read the
  landing volume or create tables. `deploy-data-contract` adds it to the domain's writer group.
  The group module needs service-principal members for that, which is built in that step.
- **The loader runs Spark only on Databricks.** CI unit-tests the contract rules and load
  decisions (`contract.py`) without Spark. `loader.py` is first exercised by the first real load
  (`deploy-data-contract`).
- **A file-arrival trigger also fires when the loader moves files into `_archive/` or
  `_rejected/`.** That run finds nothing waiting and exits; the cost is small.

## References

- [`docs/dataset-standard.md`](../../../docs/dataset-standard.md) — the rules this repo enforces.
- `setup-landing-zone` (before), `draft-data-contract` and `deploy-data-contract` (after),
  `bootstrap-infra-repo` (the same pattern for the Terraform repo).
