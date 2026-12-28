---
name: onboard-dataset
description: Runs the whole standard-dataset flow from a local file or folder of one feed: lands it in S3, drafts and merges the contract, deploys and merges the pipeline, job and smoke fixtures, and proves the load. Use when the user wants to onboard, test or load a new dataset from local files in one go. Not for a single step (use draft-data-contract or deploy-data-contract).
argument-hint: "<file-or-folder>"
metadata:
  layer: data
  kind: workflow
  risk: writes-infra
  requires: [manage-auth, setup-landing-zone, bootstrap-datasets-repo, draft-data-contract, deploy-data-contract]
---

# Onboard dataset

## Goal

One command turns a local file, or a folder of files from the same feed, into a loaded standard
table in Databricks. It covers landing in S3, the contract PR, the deploy PR, CI's deploy and
smoke test, and the load check. It chains `draft-data-contract` and `deploy-data-contract`
rather than repeating them. It does not create a domain's landing zone or access groups, and it
handles one dataset per run.

## When to use

### Use when

- The user runs `/onboard-dataset <path>` or asks to onboard, test or load a new dataset from a
  local file or folder, start to finish.
- The user wants to try the complete framework on a sample file.

### Do not use when

- The domain has no landing zone yet — run `setup-landing-zone` (and `manage-catalog-access` for
  its writer group) first; this skill stops at preflight if so.
- Only the contract is wanted, or the file is already in the landing folder and only needs a
  contract — use `draft-data-contract`.
- The contract is merged and only the deploy is left — use `deploy-data-contract`.
- The folder holds several different feeds — split it, one folder per dataset, and run once per
  folder.

## Inputs

### From the user

Ask one question at a time, offering the suggestion as the default:

- **Path** — the slash command argument: a file, or a folder of files of one feed (same format;
  CSV files must share a header). Ask for it if missing.
- **Environment** — default `dev`. Shared targets deploy only from CI.
- **Domain** — must have a landing zone (`/Volumes/<env>_<domain>/landing/files`).
- **Source and dataset** — lower snake case; the table becomes `<source>_<dataset>`. Suggest the
  dataset from the file name (`inspect` prints one).
- **The contract answers** — exactly the questions `draft-data-contract` asks (description,
  owner and steward, support, load type and key, frequency and latency, per-column descriptions
  and classifications).
- **Merge permission** — whether PRs may be merged once their checks pass, and with `--admin`
  where the repo requires an approval the user cannot give themselves. Follow a standing
  instruction from the user if there is one; otherwise ask once at the start.

### From the repo

- `.claude/skills/onboard-dataset/onboard.sh` — execute: inspect, preflight, land, smoke, merge,
  wait-deploy, finish.
- `.claude/skills/draft-data-contract/draft.sh` and `draft.py` — execute: profile, write, lint,
  pr.
- `.claude/skills/deploy-data-contract/deploy.sh` — execute: job, pr, run, status.
- The datasets repo (`scripts/lib/repos.sh`) and its `docs/dataset-standard.md`.

### From upstream skills

- `setup-landing-zone` — the domain's catalog and landing volume.
- `manage-catalog-access` — the datasets service principal in `acl_<env>_<domain>_writer`.
- `bootstrap-datasets-repo` — the datasets repo, its CI and identity.

## Prerequisites

- [ ] `setup-local-env` done (DuckDB, PyYAML and jsonschema in the accelerator `.venv`).
- [ ] Databricks and GitHub logins work (`manage-auth`); the user can write the landing volume
      (member of the domain's writer or owner group).
- [ ] The domain has a landing zone and the datasets service principal is in its writer group
      (once per domain).
- [ ] The datasets repo is checked out with no uncommitted changes.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Inspect the path and gather names
- [ ] Step 2: Preflight
- [ ] Step 3: Land the files in S3
- [ ] Step 4: Draft the contract and merge it
- [ ] Step 5: Write the pipeline, job and smoke fixtures, and merge them
- [ ] Step 6: Wait for CI's deploy and smoke test
- [ ] Step 7: Validate the load
```

`$S` below is `${CLAUDE_SKILL_DIR}/onboard.sh`; `$D` is
`.claude/skills/draft-data-contract/draft.sh`; `$P` is
`.claude/skills/deploy-data-contract/deploy.sh`. Keep scratch files in the session scratchpad.

### Step 1: Inspect the path and gather names

```
bash $S inspect <path>
```

It lists the files, their format, the one to profile, and a suggested dataset name. It fails on
mixed formats or CSV headers; then ask the user to split the folder. Ask for environment,
domain, source and dataset.

### Step 2: Preflight

```
bash $S preflight <env> <domain>
```

Stop if it fails. For a missing landing zone, offer `setup-landing-zone`; for a dirty datasets
repo, have the user commit or stash.

### Step 3: Land the files in S3

```
bash $S land <path> <env> <domain> <source> <dataset>
```

Copies every file into `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/`, which is the
domain's S3 landing prefix. The files wait there; no job exists for them yet.

### Step 4: Draft the contract and merge it

Follow `draft-data-contract` from its Step 2, on the local file `inspect` picked (no fetch
needed):

```
bash $D profile <file> <format> [key=value ...] > <scratch>/profile.json
# ask the contract questions one at a time, write <scratch>/answers.json
bash $D write <scratch>/profile.json <scratch>/answers.json
bash $D lint
bash $D pr <domain> <source>_<dataset>
bash $S merge <pr url> [--admin]
```

Show the profile and the answers before writing. `merge` waits for the `validate` check and
fails if it does; fix the contract on the branch, push, and run `merge` again.

### Step 5: Write the pipeline, job and smoke fixtures, and merge them

```
bash $P job <domain> <table>
bash $S smoke <domain> <table>
bash $P pr <domain> <table>
bash $S merge <pr url> [--admin]
```

`smoke` writes a file that must be rejected and, for `merge` datasets only, a one-row fictional
file that must load. For `full` and `append` it skips the loaded fixture and says why: it would
replace or grow the dev table on every deploy.

### Step 6: Wait for CI's deploy and smoke test

```
bash $S wait-deploy <deploy pr url>
```

Prints the deploy result and each smoke fixture's `PASS`/`FAIL`. The smoke step may start the
job directly, because a new trigger ignores files that were there before it. That run also loads
the landed files. On failure, read the printed log, fix through a new PR to the datasets repo,
and repeat.

### Step 7: Validate the load

```
bash $S finish <env> <domain> <table>
```

If the landed files are still waiting, it starts the job and waits. Then it prints `load_log`,
the table's row count, and the landing, `_archive` and `_rejected` folders. Each landed file
must show `loaded`, or `rejected` with a reason the user accepts (for example, a real data
problem in the file). Proceed only when every landed file is accounted for.

## Outputs

### Files changed

- `<datasets-repo>/datasets/<domain>/<table>/contract.odcs.yaml` — via the contract PR.
- `<datasets-repo>/datasets/<domain>/<table>/pipeline.py`, `job.yml`, `smoke/` — via the deploy
  PR.
- S3: the landed files, then moved by the loader to `_archive/` or `_rejected/`.
- Databricks: the job `standard_<domain>_<table>_loader` and the table
  `<env>_<domain>.standard.<table>`.

### Report to the user

- Both PR links, and the deploy workflow result with each smoke fixture.
- The job (name, trigger folder) and the table with its row count.
- Every landed file and its outcome; reasons for any rejects.
- Every default chosen without an explicit answer, so the user can correct it in a follow-up PR.

## Verification

- `bash $P status <env> <domain> <table>` shows a `load_log` row for every landed file, and the
  table's count matches the loaded rows.
- `databricks jobs list --name standard_<domain>_<table>_loader` finds the job, running as the
  datasets service principal with its trigger unpaused.
- The landing folder `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/` holds no landed
  file.

## Rules

### Always

- Run the steps in order. Never deploy a dataset whose contract PR is not merged.
- Ask the contract questions one at a time, and show the answers before writing.
- Merge only with the user's permission: their standing instruction, or an answer at the start.
- Keep smoke fixtures fictional; let `onboard.sh smoke` decide whether a loaded fixture is safe.
- Treat a rejected landed file as a finding to report, not something to hide by editing the
  contract until it passes.

### Never

- Deploy `dev` or `prod` from the laptop (`bundle deploy -t dev|prod`); only CI deploys.
- Overwrite a file already in the landing folder, or move landed files by hand.
- Put real personal data in the contract's examples or the smoke fixtures; both repos may be
  public.
- Onboard more than one feed per run.

## Known issues

- **One feed per run.** A folder with several feeds must be split; `inspect` refuses mixed
  formats or CSV headers.
- **Merges may need `--admin`.** When the datasets repo requires an approving review and the user
  is its only maintainer, a plain merge is blocked.
- **The first load can wait for the smoke step.** A new trigger ignores files landed before it,
  so the landed files load with the smoke step's direct start, or with `finish`.
- **A real reject stops the "all loaded" result.** If a landed file breaks the contract, it goes
  to `_rejected/` with the reason. Either the file or the contract is wrong; decide with the user.

## References

- [`docs/dataset-standard.md`](../../../docs/dataset-standard.md) — read: dataset folders,
  contract fields, load types.
- `draft-data-contract` — read: the contract questions and their defaults (Step 4).
- `deploy-data-contract` — read: the job, personal test, and known serverless issues (Step 5).
