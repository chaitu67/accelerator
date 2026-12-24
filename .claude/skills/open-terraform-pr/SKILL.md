---
name: open-terraform-pr
description: Commits pending changes in the databricks repo to a branch, pushes it, and opens a pull request against main so the CI plan runs and the change is reviewed instead of pushed straight to main. Use when local Terraform or other databricks repo changes are ready to submit, or the user asks to commit, push, or open a PR for them. Not for scaffolding the pipeline itself (use create-cicd-workflows).
metadata:
  layer: foundation
  kind: cross-cutting
  risk: writes-code
  requires: [check-cicd-prerequisites]
---

# Open a Terraform PR

## Goal

Move a change in the `databricks` repo through the pipeline: branch → commit → push → PR, so
`terraform-plan.yml` runs on the PR and gives reviewers the plan output. Pushing straight to `main`
bypasses the PR gate for anyone with admin rights, which defeats the review gates (PR + approval,
and the `production` environment approval before apply). The skill ends at "PR opened"; it never
merges, approves, or applies.

## When to use

### Use when

- There are local changes ready to submit (e.g. from `create-workspace`'s `implement.sh`, or any
  edit under `infrastructure/`).
- The user asks to commit, push, or open a PR for Databricks Terraform changes.
- The current branch has unpushed commits ahead of `origin/<base-branch>` that need a PR.

### Do not use when

- The pipeline itself doesn't exist yet — use `create-cicd-workflows` (after
  `check-cicd-prerequisites`) instead.
- The change is still work in progress the user wants to keep local — this skill pushes and opens
  a PR immediately; it doesn't stage a "draft nobody sees yet."
- The user wants the PR merged — merging is a human decision.

## Inputs

### From the user

Ask, or infer from context (e.g. what `create-workspace`'s `implement.sh` just scaffolded), rather
than guessing generically:

- **A short description of the change** — derives the branch name (e.g.
  `infra/add-workspace-resources`) and is the basis for the commit message and PR title. Say what
  actually changed and why; never just "update files". No default.
- **Whether this is truly ready for review** — the skill pushes and opens a PR immediately.
  Default: ask; do not assume.
- **Base branch** — what the PR targets. Default `main`.

### From the repo

- `databricks` repo working tree and current branch — uncommitted changes and unpushed commits.
- `.gitignore` in `infrastructure/` — keeps `terraform.tfstate`, `terraform.tfstate.backup`, and
  `terraform.tfvars` out of the commit.

### From upstream skills

- None.

## Prerequisites

- [ ] `check-cicd-prerequisites` has passed (run it or confirm) — this skill assumes the pipeline
      it submits changes into already exists.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Settle the change description and readiness
- [ ] Step 2: Check the .gitignore
- [ ] Step 3: Open the PR
- [ ] Step 4: Validate the plan run
```

### Step 1: Settle the change description and readiness

Gather the inputs above. Confirm the change is ready for review before going further.

### Step 2: Check the .gitignore

`git add -A` is safe here because `.gitignore` (already in place in `infrastructure/`) keeps
`terraform.tfstate`, `terraform.tfstate.backup`, and `terraform.tfvars` out — not despite it. If
`.gitignore` is ever missing or changed, re-check before trusting a blanket `git add -A`.

### Step 3: Open the PR

Execute:

```
bash ${CLAUDE_SKILL_DIR}/open-pr.sh <branch-name> <commit-message> <pr-title> [pr-body] [base-branch]
```

- Uncommitted changes in the working tree: creates `<branch-name>` off `<base-branch>` (default
  `main`) — or reuses the current branch as-is if already off `main` — stages everything
  (`git add -A`; `.gitignore` already keeps `terraform.tfstate`/`terraform.tfvars` out, confirmed
  in this project), and commits with `<commit-message>`.
- Clean working tree but the current branch has commits ahead of `origin/<base-branch>` that
  haven't been pushed: skips straight to pushing them (no new commit) — `<commit-message>` can be
  empty in this case.
- Pushes the branch and opens a PR via `gh pr create --base <base-branch> --head <branch-name>`.
  If a PR already exists for that branch, reports its URL instead of creating a duplicate.
- Prints the PR URL.

### Step 4: Validate the plan run

`terraform-plan.yml` fires automatically once the PR exists (any change under
`infrastructure/**`). Check back on that run; don't assume the plan succeeded. If it fails, fix the
change locally and re-run Step 3 on the same branch.

## Outputs

### Files changed

- A commit on `<branch-name>` in the `databricks` repo, pushed to `origin`; a PR against
  `<base-branch>`.

### Report to the user

- The PR URL (new or already-existing).
- Status of the `terraform-plan.yml` run and a summary of the plan, destroys on their own line.
- That merging is theirs: after the plan comment looks right and the PR has its required approval,
  they merge it (GitHub UI, or `gh pr merge` only if they explicitly ask). Merging is what triggers
  `terraform-apply.yml`.

## Verification

- `gh pr view <branch-name>` shows an open PR against `<base-branch>`.
- The PR's `terraform-plan.yml` check has run and its plan comment is posted.

## Rules

### Always

- Go through a feature branch (new or existing) and a PR.
- Write a commit message and PR title that describe the actual change, gathered from the
  user/context first.
- Show the plan and leave merge (which triggers apply) to an explicit human decision.
- Keep examples generic — the repos are public.

### Never

- Never push directly to `main` (or whatever `base-branch` is).
- Never merge, approve, or force-push a PR — review and merge are always a human action.
- Never commit with a generic placeholder message ("wip", "update").
- Never run `terraform apply` locally — apply happens only in `terraform-apply.yml` after merge.

## Known issues

- None.

## References

- `${CLAUDE_SKILL_DIR}/open-pr.sh` — execute: branch, commit, push, and open (or report) the PR.
