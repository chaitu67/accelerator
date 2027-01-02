---
name: bootstrap-infra-repo
description: Creates a new user's own infra repo on GitHub, records it in accelerator/.env, clones it, and fills it with the Terraform project and framework files so every later skill works against it. Use when a new user has no infra repo yet, or asks to create or bootstrap their infrastructure repo. Not for an infra repo that already exists (use clone-sibling-repos or scaffold-infrastructure).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-infra
  requires: [setup-local-env, manage-auth]
---

# Bootstrap infra repo

## Goal

A new user ends with their own infra repo on GitHub, recorded as `INFRA_REPO_URL` in
`accelerator/.env`, checked out next to the accelerator, and holding a Terraform project that
validates: every resource module, pattern 01, `docs/naming-conventions.md` and empty
`*.auto.tfvars`. It creates no cloud resources and sets up no CI; those are later skills.

## When to use

### Use when

- A new user has cloned the accelerator and has no infra repo yet.
- The user asks to create, set up, initialize, or bootstrap their own infrastructure repo.
- An infra repo exists but is empty, and the user wants the framework files in it.

### Do not use when

- The infra repo already exists with content and only needs cloning — use `clone-sibling-repos`.
- Only the base Terraform project is missing from an existing repo — use `scaffold-infrastructure`.
- The user wants CI/CD — use `check-cicd-prerequisites` after this skill.

## Inputs

### From the user

- **GitHub owner** — user or organization that will own the repo. Default: the logged-in user
  (`gh api user --jq .login`); confirm it.
- **Repo name** — no default; suggest `<org>-data-platform`. Ask.
- **Visibility** — default private. Public is allowed; say that branch protection and required
  reviewers on a private repo need a paid GitHub plan.
- **Databricks account ID** — needed for `account.auto.tfvars`; read from `DATABRICKS_ACCOUNT_ID`
  in `.env`. If unset, ask the user to look it up in the account console and record it with
  `manage-auth/auth.sh set DATABRICKS_ACCOUNT_ID <id>`. Never guess it.

### From the repo

- `${CLAUDE_SKILL_DIR}/bootstrap.sh` — the three subcommands this skill runs.
- `docs/naming-conventions.md`, `tool-versions` and `.claude/skills/build-pattern-module/templates/`
  — the framework files copied into the new repo (`tool-versions` pins the Terraform version CI uses).
- Each resource skill's `implement.sh` and `scaffold-infrastructure/init.sh` — run by `populate`.

### From upstream skills

- `setup-local-env` — Terraform, git and the GitHub CLI installed.
- `manage-auth` — `accelerator/.env` exists and GitHub login works.

## Prerequisites

- [ ] `accelerator/.env` exists (`manage-auth`), and `manage-auth/auth.sh check github` passes.
- [ ] `terraform` is on PATH (`setup-local-env`).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Confirm owner, name, visibility
- [ ] Step 2: Create, record and clone the repo
- [ ] Step 3: Populate the repo
- [ ] Step 4: Publish the first commit
- [ ] Step 5: Validate
```

### Step 1: Confirm owner, name, visibility

Collect the inputs above, then state exactly what will be created
(`<owner>/<name>`, private or public) and get an explicit yes. Creating a GitHub repo is outward
facing.

### Step 2: Create, record and clone the repo

Run:

```bash
${CLAUDE_SKILL_DIR}/bootstrap.sh create <owner>/<name>            # add --public if chosen
```

It reuses a repo that already exists, sets `INFRA_REPO_URL` in `.env` through
`manage-auth`, and clones next to the accelerator. If the clone target exists and is not a git
checkout it stops; ask the user, never delete it.

### Step 3: Populate the repo

Run:

```bash
${CLAUDE_SKILL_DIR}/bootstrap.sh populate
```

It writes only missing files and prints `created`, `kept` or `appended` for each, then runs
`terraform fmt`, `init -backend=false` and `validate`. If `validate` fails, report the error and
stop; do not hand-edit generated files.

### Step 4: Publish the first commit

Show the user the file list (`git -C <infra repo> status --short`), then run:

```bash
${CLAUDE_SKILL_DIR}/bootstrap.sh publish
```

It commits to `main` only when the repo has no commits yet and refuses local state or
`terraform.tfvars`. A repo that already has commits gets changes through `open-terraform-pr`.

### Step 5: Validate

Run the checks under Verification. If one fails, return to the step that produces it.

## Outputs

### Files changed

- `accelerator/.env` — `INFRA_REPO_URL` set (gitignored).
- `<infra repo>/infrastructure/` — Terraform root, modules, pattern 01, empty `*.auto.tfvars`,
  `account.auto.tfvars` (committed).
- `<infra repo>/docs/` — `naming-conventions.md`, `organization/patterns.md`,
  `organization/01-pattern/pattern-definition.md` (committed).
- `<infra repo>/README.md` — a short stub, only if missing.
- `<infra repo>/tool-versions` — the accelerator's pinned tool versions (committed).
- `<infra repo>/.devcontainer/`, `Makefile`, `requirements-dev.in`, `requirements-dev.txt` — the
  local dev container, written by `scaffold-devcontainer`'s scaffold step (committed).

### Report to the user

- The repo URL, local path, and visibility.
- Counts of created and kept files, and the `terraform validate` result.
- Next steps: `check-prerequisites`, then the CI/CD skills (`check-cicd-prerequisites`), then the
  first workspace (`create-serverless-workspace`).

## Verification

- `gh repo view <owner>/<name> --json url` returns the repo.
- `manage-auth/auth.sh status` shows `INFRA_REPO_URL` with the new URL.
- `python3 scripts/check_template_drift.py` reports 0 drift against the new repo.
- `git -C <infra repo> log --oneline -1` shows the bootstrap commit, and `git status` is clean.

## Rules

### Always

- Confirm owner, name and visibility before creating the repo.
- Write `.env` keys only through `manage-auth/auth.sh set`.
- Keep the framework files as copies of the accelerator's; change them in the accelerator.
- Take the Databricks account ID from the user or `.env`; never guess it.
- Generic examples only; both repos may be public.

### Never

- Never overwrite or delete an existing file or directory in the infra repo.
- Never commit `terraform.tfvars`, Terraform state, or any `.env`.
- Never run `terraform apply` or `plan` against real infrastructure here; real resources come
  later, through a PR and CI.
- Never push to `main` of a repo that already has commits.

## Known issues

- None.

## References

- `${CLAUDE_SKILL_DIR}/bootstrap.sh` — execute: `create`, `populate`, `publish`.
- `docs/naming-conventions.md` — read: the naming standard copied into the repo.
- `.claude/skills/build-pattern-module/templates/` — read: the shipped pattern 01.
