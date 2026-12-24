---
name: scaffold-pr-security-scan
description: Scaffolds a generic GitHub Actions security scan (hardcoded secrets, IaC misconfiguration) that runs on every pull request in any repo, comments results on the PR, and fails only on a curated set of critical checks. Use when the user asks to add a security scan, secrets scan, or IaC misconfiguration check on all PRs. Not for a scored whole-repo audit (use audit-repo-security).
metadata:
  layer: governance
  kind: cross-cutting
  risk: writes-code
  requires: []
---

# Scaffold a PR security scan

## Goal

Add a Checkov-based security scan workflow plus a suppression file to a target repo, so every
pull request gets a full findings comment and a check that fails only on curated critical checks.
It scans repo content generically (any language, any file type), with no dependency on the
Databricks/Terraform setup sequence; it does not do dependency-vulnerability (SCA) scanning and
does not run an audit of the repo's current state.

## When to use

### Use when

- The user asks to add a security scan, secrets scan, or IaC misconfiguration check that runs on
  all PRs before merging to prod.
- A repo (this project's or any other) needs PR-time security gating from day one.

### Do not use when

- The user wants an on-demand or scheduled, scored audit of a whole repo's current state — use
  `audit-repo-security` instead.
- The user wants to change an already-scaffolded scan — edit `security-scan.yml` or
  `.checkov.yaml` directly; this skill never overwrites them.
- The user wants Terraform plan/apply CI — use `create-cicd-workflows` instead.

## Inputs

### From the user

- **Target repo path** — where to scaffold the workflow; default `$WORKSPACE_ROOT/databricks`
  (the sibling repo). Pass an explicit path to scaffold into a different repo.

### From the repo

- The target repo must exist and be a git repo (`.git/` present); nothing else is read.

### From upstream skills

- None.

## Prerequisites

- [ ] The target repo is cloned locally as a git repo (for the default target, `clone-sibling-repos`
  establishes it).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Confirm the target repo
- [ ] Step 2: Run the scaffold script
- [ ] Step 3: Validate the scaffolded files
```

### Step 1: Confirm the target repo

Confirm which repo to scaffold into. Default is `$WORKSPACE_ROOT/databricks`; use an explicit
path for any other repo.

### Step 2: Run the scaffold script

Execute:

```
bash ${CLAUDE_SKILL_DIR}/scaffold.sh [path-to-target-repo]
```

It is idempotent: if `security-scan.yml` or `.checkov.yaml` already exists in the target repo it
is reused as-is and never overwritten. If the target is missing or not a git repo, the script
exits with `Error: target repo not found at <path> (or not a git repo).`

What it writes:

- `.github/workflows/security-scan.yml`, triggered on **every** `pull_request` (no `paths:`
  filter — unlike `terraform-plan.yml`, which only fires on `infrastructure/**` changes). It runs
  [Checkov](https://www.checkov.io/) (Python, `pip install`-ed in the workflow — no third-party
  GitHub Action wrapper beyond first-party `actions/*`) across two frameworks in one pass:
  - `secrets` — hardcoded credentials/tokens/keys anywhere in the repo.
  - `terraform` (plus whatever other IaC frameworks Checkov auto-detects — CloudFormation,
    Kubernetes manifests, Dockerfiles, etc., if present) — public S3 buckets, wildcard IAM policy
    actions/resources, unencrypted resources, publicly-assumable IAM roles, and similar.
- The workflow posts the full report as a PR comment every time (via `--soft-fail`, so that step
  alone never blocks), so lower-severity findings stay visible for awareness.
- It **fails the check only if one of a curated set of check IDs fails** (`CRITICAL_CHECKS` in the
  workflow, passed to a second, gating-only Checkov invocation via `-c`): wildcard IAM admin
  policies, publicly-assumable IAM roles, S3 buckets without encryption or with any public-access
  setting, and every hardcoded-secret detector.
- The PR-comment step reads Checkov's report from a file (`checkov-report/results_cli.txt`) via
  `actions/github-script` and Node's `fs` module — see Known issues for why.
- An empty (commented-out example) `.checkov.yaml` at the repo root, for suppressing
  accepted-risk findings by check ID (with a comment explaining why) instead of editing the
  workflow. Checkov auto-discovers this file from the scan directory without `--config-file`;
  both YAML-list and comma-string `skip-check` syntax work.

### Step 3: Validate the scaffolded files

Read back `.github/workflows/security-scan.yml` and `.checkov.yaml` in the target repo and
confirm the trigger is `pull_request` with no `paths:` filter and `CRITICAL_CHECKS` is present.
If the script reported an existing file was reused, tell the user it was not changed. If a file
is missing, fix the cause and rerun Step 2.

## Outputs

### Files changed

- `<target-repo>/.github/workflows/security-scan.yml` — new, to be committed in the target repo.
- `<target-repo>/.checkov.yaml` — new (commented-out example only), to be committed in the target repo.

### Report to the user

- Which files were written and which already existed and were reused untouched.
- That the scan gates only on `CRITICAL_CHECKS`; everything else is comment-only.
- That SCA/dependency scanning is not included, and the suggested alternatives if it matters.

## Verification

- Both files exist in the target repo with the content above.
- On the target repo's next pull request, the security scan check runs and posts a PR comment
  with the Checkov report.

## Rules

### Always

- Run on every PR, with no path filter — "generic, across all PRs" is the explicit ask; don't
  scope it to `infrastructure/**` or any other subset unless asked.
- Raise stricter or looser gating with the user as a deliberate choice (edit `CRITICAL_CHECKS`
  in the workflow).
- Review `CRITICAL_CHECKS` whenever `CHECKOV_VERSION` is bumped.

### Never

- Never overwrite an existing `security-scan.yml`/`.checkov.yaml`; to change the scan, edit the
  file directly instead of re-running this skill.
- Never block the whole check on a finding outside `CRITICAL_CHECKS` — those are visible in the
  PR comment for awareness, not enforced; never silently tighten or loosen gating.
- Never edit `.checkov.yaml` on the user's behalf to suppress a real finding — it is for the user
  (or the PR reviewer) to mark an accepted risk, with a reason, not a tool to make CI green.
- Never add a Bridgecrew/Prisma Cloud API key to unlock severity data or SCA scanning unless the
  user explicitly asks — that is a new external account/secret dependency this skill defaults away from.

## Known issues

- **No SCA.** Checkov's `sca_package`/`sca_image` frameworks refuse to run at all without a paid
  Bridgecrew/Prisma Cloud API key (`ModuleNotEnabledError`, confirmed empirically). If
  dependency scanning matters for the target repo, add a separate tool alongside (e.g. Trivy in
  vuln-only mode, or GitHub's own Dependabot).
- **No severity in free Checkov.** Free/open-source Checkov assigns no severity to any check
  (`severity: None` on every finding in JSON output; real severity is a paid Bridgecrew/Prisma
  Cloud feature), so `--hard-fail-on CRITICAL`/`HIGH` silently never fires with the free CLI and
  can't be used the way the earlier Trivy-based version of this workflow did.
  That is why `CRITICAL_CHECKS` is hand-curated, not computed from severity. New secret detectors
  get new `CKV_SECRET_<N>` ids that are not automatically included — review the list on every
  `CHECKOV_VERSION` bump.
- **Why the PR comment reads a file, not a GitHub Actions expression.** This project has twice
  broken a PR-comment step by interpolating tool output containing literal `${...}` sequences
  (IAM policy JSON, both times) into a JS template literal via `${{ steps.X.outputs.stdout }}` —
  see `create-cicd-workflows` for that history. Checkov findings routinely quote IAM policy
  snippets too. Instead of that skill's env-var workaround, this workflow has Checkov write
  `checkov-report/results_cli.txt` and the `actions/github-script` step reads it with Node's
  `fs` — no expression or template-literal interpolation of scanner output. Prefer this
  file-read pattern over the env-var pattern whenever the wrapped tool can write its output to a
  file (not every tool can, e.g. `terraform plan` cannot easily be redirected in the same
  invocation that also saves a plan file).
- This is a governance-layer skill: it has no dependency on cloning, local tooling, Terraform
  scaffolding, CI/CD setup or a deployed workspace (`01`–`05`), so it works standalone in any repo.

## References

- `${CLAUDE_SKILL_DIR}/scaffold.sh` — execute: writes `security-scan.yml` (with `CHECKOV_VERSION`
  and `CRITICAL_CHECKS`) and `.checkov.yaml` into the target repo, never overwriting.
