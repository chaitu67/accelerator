# Getting started

From nothing to a Databricks platform on AWS that is managed by Terraform, deployed only through
pull requests, and gated by an approval. Work through the steps in order. Each step is marked:

- **You**: something only you can do (create an account, click through a browser login, approve).
- **Skill**: ask Claude Code in this repo and name the skill, or just describe the goal. The skill
  runs the commands and stops to ask whenever a decision is yours.

Credentials stay on your machine in `accelerator/.env`, which git ignores. Read
[`docs/auth-standard.md`](docs/auth-standard.md) for how that file works. Never paste a secret
into the chat.

## 0. Before you start

| Who | What |
|---|---|
| You | A Mac with [Homebrew](https://brew.sh) and [Claude Code](https://claude.com/claude-code). |
| You | An AWS account where you can create IAM roles, S3 buckets and an OIDC provider. Prefer IAM Identity Center (SSO); an IAM user's access keys also work. |
| You | A Databricks account on AWS ([accounts.cloud.databricks.com](https://accounts.cloud.databricks.com)), Premium tier or above, where you are an account admin. Copy the **account ID** from the account console's user menu. |
| You | A GitHub account. A public infra repo works on any plan; a private one needs a paid plan for the approval gate and branch protection (step 10). |

Scope: AWS only, GitHub only, macOS with Homebrew.

## 1. Local setup

| # | Who | Step |
|---|---|---|
| 1 | You | `git clone https://github.com/chaitu67/accelerator.git && cd accelerator`, then start Claude Code there. |
| 2 | Skill | **setup-local-env**: installs Terraform, the AWS, Databricks and GitHub CLIs, and a Python venv. |
| 3 | You | `cp .env.example .env && chmod 600 .env`. Choose a method per provider (`AWS_AUTH_METHOD`, `DATABRICKS_AUTH_METHOD`, `GITHUB_AUTH_METHOD`; `sso` wherever possible). If you use AWS keys, type them into `.env` yourself. Leave `DATABRICKS_WORKSPACE_HOST` blank: no workspace exists yet. |
| 4 | Skill | **manage-auth**: records the non-secret settings (for example `DATABRICKS_ACCOUNT_ID`) and logs in to each provider. |
| 5 | You | Complete each browser login it opens. |

## 2. Your infra repo

| # | Who | Step |
|---|---|---|
| 6 | Skill | **bootstrap-infra-repo**: asks for a repo name and visibility, creates the repo on GitHub, records it in `.env`, clones it next to the accelerator, fills it with the Terraform project, modules, pattern 01 and naming conventions, validates it, and pushes the first commit. |
| 7 | Skill | **check-prerequisites**: confirms the toolchain, logins and Terraform project are all in place. |

## 3. CI/CD

| # | Who | Step |
|---|---|---|
| 8 | Skill | **setup-remote-backend**: creates the S3 state bucket and moves Terraform state there. |
| 9 | Skill | **configure-github-oidc**: keyless CI auth to AWS (OIDC role) and Databricks (a service principal with federation policies). Use `-` for the workspace URL, since none exists yet. |
| 10 | You | When asked, decide whether the CI service principal gets the Databricks **account admin** role. CI needs it to create workspaces. |
| 11 | Skill | **create-cicd-workflows** and **scaffold-pr-security-scan**: write the plan, apply and security-scan workflows; **open-terraform-pr** submits them. |
| 12 | You | Merge that first pull request. |
| 13 | Skill | **configure-github-repo**: adds the `production` environment with you as required reviewer, protects `main`, and turns on branch cleanup. |
| 14 | Skill | **check-cicd-prerequisites**: should report everything in place, with one warning (`DATABRICKS_HOST` not set) until step 17. |

## 4. First workspace

| # | Who | Step |
|---|---|---|
| 15 | Skill | **create-serverless-workspace**: adds the workspace to `serverless_workspaces.auto.tfvars`, including the CI service principal's application ID (`gh variable get DATABRICKS_CLIENT_ID`) in `admin_service_principals`, and opens the pull request. |
| 16 | You | Review the plan on the pull request, merge, and approve the `production` deployment in GitHub Actions. |
| 17 | Skill | **configure-github-oidc**, Step 6: points CI at the new workspace. Then **manage-auth** sets `DATABRICKS_WORKSPACE_HOST` and `DATABRICKS_WORKSPACE_PROFILE` and logs you in to the workspace. |

## 5. Build out

Every change from here on follows the same loop: a skill edits a committed `*.auto.tfvars` file
and opens a pull request, you review the plan, you merge and approve the apply.

| Goal | Skills |
|---|---|
| Unity Catalog catalogs | **create-catalog** |
| Groups and catalog grants | **manage-catalog-access** |
| Volumes | **create-volume** |
| A whole organization (business units, environments, lines of business) | **discover-org-structure**, then **map-org-pattern**, **plan-org-deployment**, **deploy-organization** |
| Standard datasets (file loads defined by data contracts) | **setup-landing-zone** for a domain, then **bootstrap-datasets-repo** once; see [`docs/dataset-standard.md`](docs/dataset-standard.md) |
| A new dataset from a local file or folder, end to end | **`/onboard-dataset <path>`** (lands it in S3, contract PR, deploy PR, CI deploy and smoke, load check) |

Names follow [`docs/naming-conventions.md`](docs/naming-conventions.md). Worked organization
examples, all fictional, are in [`docs/examples/`](docs/examples/).

## If something fails

- Run **check-prerequisites** (local) or **check-cicd-prerequisites** (CI). Every gap they report
  names the skill that fixes it.
- `manage-auth/auth.sh status` shows which settings `.env` holds, without printing secrets.
- Known limitations and their workarounds are in [`docs/known-issues/`](docs/known-issues/).
