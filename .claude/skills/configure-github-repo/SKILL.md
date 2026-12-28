---
name: configure-github-repo
description: Sets the infra repo's GitHub guard rails: a production environment with a required reviewer in front of apply, branch protection on main, and branch cleanup after merge. Use when the CI/CD audit reports the production environment or branch protection missing, or the user asks to protect main or add the apply approval gate. Not for CI credentials (use configure-github-oidc).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-infra
  requires: [manage-auth]
---

# Configure GitHub repo

## Goal

The infra repo on GitHub has a `production` environment that only a named reviewer can approve
and only protected branches can deploy, branch protection on `main`, and head branches deleted
after merge. It changes GitHub settings only; it writes no files and no cloud resources.

## When to use

### Use when

- `check-cicd-prerequisites` reports the `production` environment or branch protection missing.
- The user asks to protect `main`, require reviews, or add the approval gate before apply.
- A new infra repo was just published by `bootstrap-infra-repo`.

### Do not use when

- CI cannot authenticate to AWS or Databricks — use `configure-github-oidc` instead.
- The workflow files themselves are missing — use `create-cicd-workflows` instead.

## Inputs

### From the user

- **Repo** (`owner/repo`) — default: the infra repo's `origin`; confirm it.
- **Reviewer** — GitHub login that approves applies. Default: the logged-in user.
- **Approvals on pull requests** — default 1. A sole maintainer then merges with admin bypass
  (`enforce_admins` stays off); say so.
- **Environment name** — default `production`, matching `terraform-apply.yml`.

### From the repo

- `.github/workflows/security-scan.yml` in the GitHub repo — if present, its `scan` check
  becomes required. Other checks are added with `--required-check NAME` (repeatable), e.g.
  `validate` for the standard-datasets repo.

### From upstream skills

- `manage-auth` — GitHub login with admin rights on the repo.

## Prerequisites

- [ ] `manage-auth/auth.sh check github` passes, as a repo admin.
- [ ] The repo has a `main` branch (`bootstrap-infra-repo publish`).
- [ ] The repo is public, or on a paid GitHub plan: private repos on GitHub Free cannot have
      environment reviewers or branch protection.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Show current settings
- [ ] Step 2: Confirm and apply
- [ ] Step 3: Validate
```

### Step 1: Show current settings

Run:

```bash
${CLAUDE_SKILL_DIR}/configure.sh [owner/repo] --check
```

Show the user the result next to the target settings from the Goal.

### Step 2: Confirm and apply

Get an explicit yes for the repo, reviewer and approval count, then run:

```bash
${CLAUDE_SKILL_DIR}/configure.sh [owner/repo] --reviewer <login> --approvals <n>
```

It overwrites the environment and `main` protection with these values (both are PUTs). If GitHub
refuses with a plan error, report it and stop.

### Step 3: Validate

Run `configure.sh --check` again and compare with the target. Then re-run
`check-cicd-prerequisites`.

## Outputs

### Files changed

- None. GitHub settings only: environment, `main` protection, `delete_branch_on_merge`.

### Report to the user

- The repo, reviewer, approval count and required checks now in force.
- That merging their own PRs needs admin bypass while approvals are 1 or more.

## Verification

- `configure.sh --check` shows the environment with the reviewer and branch policy
  `protected_branches`, and `main` protection with the chosen approvals.
- `gh api repos/<owner>/<repo> --jq .delete_branch_on_merge` prints `true`.

## Rules

### Always

- Show the current settings and confirm before changing them.
- Require `scan` only when the security-scan workflow exists, and never require the plan check:
  it is path-filtered and would block docs-only PRs.

### Never

- Never turn on `enforce_admins` or remove a reviewer without the user asking.
- Never change repo visibility or plan; tell the user instead.

## Known issues

- None.

## References

- `${CLAUDE_SKILL_DIR}/configure.sh` — execute: report or apply the settings.
