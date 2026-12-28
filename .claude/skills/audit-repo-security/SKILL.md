---
name: audit-repo-security
description: Audits a whole repo's security (GitHub settings, secrets, IaC misconfiguration, Actions hygiene, AWS S3 hardening) and scores it 0-100 against a fixed severity-weighted rubric, on demand or scheduled. Use when the user asks for a security scan, audit or review, asks "are there vulnerabilities", or wants a recurring security check. Not for PR-time CI gating (use scaffold-pr-security-scan).
metadata:
  layer: governance
  kind: cross-cutting
  risk: writes-docs
  requires: []
---

# Audit repo security

## Goal

Produce one scored, dated security report for a whole target repo's current state and save it as
a new exemplar. Repo-agnostic and standalone in any repo; it gathers and judges, but does not fix
findings, scaffold CI, or change repo settings.

## When to use

### Use when

- The user asks for a security scan, audit, or review, or asks "are there vulnerabilities".
- The user wants a recurring or scheduled security check of a repo.

### Do not use when

- The user wants CI that scans every PR diff and gates merges — use `scaffold-pr-security-scan`
  instead. This skill complements it and does not replace it.

## Inputs

### From the user

- **Target repo path(s)** — what to audit; default the current directory.
- **Schedule interval and targets** — only if a recurring run is wanted; no default, must be
  confirmed explicitly.

### From the repo

- `exemplars/` (next to this file) — the most recent exemplar, for report style and the
  accepted-risk ledger.
- The target repo's settings (via `gh`), files, workflows, Terraform/tfvars, and S3 buckets named
  literally in them (via `aws`) — gathered by `scan.sh`.

### From upstream skills

- None.

## Prerequisites

- [ ] The target path is a git repo (`scan.sh` exits with `Error: '<path>' is not a git repo (no .git/).` otherwise).
- [ ] Optional, for fuller signal: `gh` authenticated with enough token scope, `aws` credentials,
  and `checkov` installed (`setup-local-env` installs the toolchain). Each missing one only skips its section.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Gather raw signal
- [ ] Step 2: Read the most recent exemplar
- [ ] Step 3: Score the findings
- [ ] Step 4: Write the report
- [ ] Step 5: Save it as a new exemplar
- [ ] Step 6: Validate the report
- [ ] Step 7: Schedule a recurring run (only if asked)
```

### Step 1: Gather raw signal

Execute:

```
bash ${CLAUDE_SKILL_DIR}/scan.sh [path-to-target-repo]
```

Defaults to the current directory. Prints raw, unscored signal to stdout in labelled sections:
repo settings (visibility, secret scanning/Dependabot/push-protection status, branch protection,
environment protection rules), a hardcoded-secrets grep, local credential files (tracked `.env`
files, whether `.env` is gitignored, its local mode), GitHub Actions workflow
permissions/pinning/trigger-type audit, Terraform/IaC presence (running `checkov` locally if
installed, else falling back to the most recent CI scan's PR comment if `gh`/a PR exists), and AWS
S3 bucket hardening (public-access block, encryption, versioning) for any bucket name found
literally in the target repo's Terraform/tfvars. Every section degrades to "not
applicable"/"skipped" rather than erroring.

**The script only gathers; it never scores or writes prose.** Read its full output, then apply
the rubric yourself — severity judgment (exploitable now or a defense-in-depth gap; new, or a risk
the user already explicitly accepted) needs a human reviewer's reasoning, not a mechanical rule.

If `scaffold-pr-security-scan` isn't set up in the target repo, record that as a finding rather
than silently skipping CI-related checks.

### Step 2: Read the most recent exemplar

Read the most recent file in `exemplars/` (sorted by filename — they're numbered) for:

1. **Style** — section headers, tone, level of detail. Match it; don't reinvent the format.
2. **The accepted-risk ledger** — risks a user already explicitly signed off on (e.g. "CI service
   principal has account_admin, confirmed deliberate"). Carry them forward as a distinct,
   unscored section. A risk stays "accepted," not "new," until something about it actually
   changes (new evidence it materialized, the user revokes acceptance, or the config drifted since
   it was accepted). State explicitly for each entry whether it still holds as described or has
   changed.

The canonical first exemplar is
[`exemplars/0001-2026-08-29-databricks-accelerator.md`](exemplars/0001-2026-08-29-databricks-accelerator.md),
from the manual security review this skill generalizes.

### Step 3: Score the findings

Start at 100, floor at 0. For every **new or still-open, not-yet-accepted** finding, deduct once
per distinct root cause, not once per affected resource (twelve identical Checkov findings across
two S3 buckets is one root cause, one deduction, noted as affecting N resources):

| Severity | Deduction | What qualifies |
|---|---|---|
| CRITICAL | −25 | Currently exploitable: a real hardcoded live credential, a resource/permission openly exposed with no compensating control, an auth bypass. |
| HIGH | −10 | Real risk, not immediately exploitable: a free/available hardening control left off on a public-facing repo (secret scanning, Dependabot), overly broad IAM/OIDC trust, disabled required review on a shared branch. |
| MEDIUM | −5 | Real gap, low immediate risk, mostly defense-in-depth/audit-trail: missing S3 versioning/encryption/access-logging on an already access-blocked bucket, a Checkov check failing outside the target's own curated gate list. |
| LOW | −2 | Cosmetic, process-only, or already-mitigated-elsewhere gaps. |

Local credential files (`== LOCAL CREDENTIAL FILES ==`): a tracked `.env` (or `.env.*` other
than an example) is CRITICAL if it holds a live credential and HIGH otherwise; a repo that ships
`.env.example` but does not gitignore `.env` is MEDIUM; a local `.env` readable by others (mode
not 600/400) is LOW. Never open `.env` to check its contents: judge from the scan output only.

Map the final number to a band for the headline: **90–100 Excellent, 75–89 Good, 60–74 Fair,
40–59 Poor, <40 Critical.**

### Step 4: Write the report

Match `exemplars/0001-...`'s structure:

1. One-line headline: score, band, target repo(s), date.
2. **Actionable, not yet fixed** — new or still-open findings, with the deduction each contributed.
3. **Checked and clean** — things explicitly verified with no gap found.
4. **Accepted risk ledger** — carried forward from the prior exemplar, each flagged unchanged or
   changed-since-acceptance; unscored.
5. Total score with the running arithmetic, so the reader can recompute it from the findings list.

### Step 5: Save it as a new exemplar

Save as `exemplars/<NNNN>-<YYYY-MM-DD>-<repo-slug-or-slugs>.md`, incrementing `NNNN` from the
highest existing file. This is not optional: the exemplar library keeps future runs consistent in
style and honest about score trend ("did this get better or worse since last time" must be
answerable from file history, not guessed).

### Step 6: Validate the report

Recompute the score from the listed findings and deductions; confirm all five sections are
present (including "checked and clean" and every ledger entry with its unchanged/changed status)
and that no earlier exemplar was modified. Fix and recheck until all hold.

### Step 7: Schedule a recurring run (only if asked)

There is no built-in cron; use the existing mechanisms:

- **Within one long-lived session:** the `loop` skill
  (`/loop <interval> "run the audit-repo-security skill against <repo>"`).
- **Unattended, across sessions:** the `schedule` skill, creating a recurring cloud agent on a cron
  expression with a prompt that names the target repo(s) and points at this skill.

A schedule is a standing resource that keeps running after the conversation ends — confirm the
interval and target repo(s) explicitly before creating one.

## Outputs

### Files changed

- `exemplars/<NNNN>-<YYYY-MM-DD>-<repo-slug-or-slugs>.md` — new report, committed; past exemplars untouched.

### Report to the user

- Headline score and band, the actionable findings with their deductions, and the arithmetic.
- Ledger entries whose status changed since acceptance.
- The saved exemplar path, and the schedule created (if any).

## Verification

- The new exemplar file exists with the next `NNNN`, and `git status` shows no change to earlier exemplars.
- The score in the headline equals 100 minus the listed deductions (floored at 0).

## Rules

### Always

- Show which findings produced which deductions for every score.
- State for each ledger entry whether it is unchanged or changed; never drop one silently.
- Include the "checked and clean" section — an audit that only lists problems is
  indistinguishable from one that didn't check the rest.
- Degrade per check (missing `gh`/`aws`/`checkov`, insufficient token scope, no Terraform, no
  GitHub Actions) rather than failing the whole run; this must work standalone in any repo.

### Never

- Never invent a score without showing the deductions behind it.
- Never re-deduct for a ledger-accepted risk unless something about it has actually changed.
- Never edit or delete a past exemplar — the history is the point.
- Never set up a recurring schedule without the user explicitly confirming the interval and target(s).

## Known issues

- This is a governance-layer skill: no dependency on cloning, local tooling, Terraform scaffolding,
  CI/CD setup or a deployed workspace (`01`–`05`).
- Relation to `scaffold-pr-security-scan`: that skill scaffolds CI that runs
  Checkov on every PR diff and gates on a curated critical-check list; this one audits the whole
  repo's current state on demand or on schedule.

## References

- `${CLAUDE_SKILL_DIR}/scan.sh` — execute: gathers raw, unscored signal in labelled sections.
- `exemplars/` — read: numbered past reports; the latest is the style guide and accepted-risk ledger source.
