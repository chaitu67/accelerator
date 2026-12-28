---
name: draft-data-contract
description: Profiles a file that landed in a domain's landing volume and drafts its ODCS v3.2.0 data contract, asking only for what the file cannot tell, then opens a pull request in the standard-datasets repo. Use when a new file feed has landed and needs a contract, or the user asks to onboard, describe, or write a contract for a landed file. Not for deploying it (use deploy-data-contract).
metadata:
  layer: data
  kind: capability
  risk: writes-code
  requires: [setup-local-env, manage-auth, setup-landing-zone, bootstrap-datasets-repo]
---

# Draft data contract

## Goal

A landed file becomes `datasets/<domain>/<source>_<dataset>/contract.odcs.yaml` in the
standard-datasets repo (the dataset's own folder, named after its table), as a pull request: an ODCS v3.2.0 contract with every field
[`docs/dataset-standard.md`](../../../docs/dataset-standard.md) makes mandatory, checked against
the published ODCS schema and the standard before it is written. It does not deploy anything,
create tables or move the file.

## When to use

### Use when

- A file has landed in `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/` and has no
  contract yet.
- The user asks to onboard a file, describe a feed, or write a data contract for it.

### Do not use when

- The contract exists and needs a change: edit it in a PR and bump `version` (standard, section 5).
- The contract is merged and should load data — use `deploy-data-contract`.
- The domain has no landing volume — use `setup-landing-zone` first.

## Inputs

### From the user

Ask only what the profile cannot answer, one question at a time, offering the suggestion as
the default:

- **Where the file is** — `env`, `domain`, `source`, `dataset` (lower snake case), and the file
  name if not the newest one.
- **Format and options** — `csv` / `json` / `parquet`; for CSV, the delimiter and header, if not
  the defaults.
- **Description** — `purpose`, `usage`, `limitations`, and one line for the table.
- **Owner and steward** — GitHub logins. Default: the logged-in user, for both; confirm it.
- **Support channel** — default: the datasets repo's issues page.
- **Load type** — `full`, `append` or `merge`. For `merge`, the primary key (offer the profile's
  candidate keys).
- **Frequency and latency** — how often a file is expected, and how fast it must be loaded.
  Default: daily and 4 hours.
- **Per column** — a one-line description for each. Draft these from the column names and
  examples, then have the user confirm or edit them. Also confirm the classification the profile
  suggests: PII must be `confidential` or higher.

### From the repo

- The datasets repo (`scripts/lib/repos.sh`): `src/standard_ingest/contract.py` (the rules and
  the pinned `ODCS_VERSION`), `schema/` (the ODCS JSON schema), `scripts/check_contracts.py`.
- `.claude/skills/draft-data-contract/answers.example.json` — the answers file shape.

### From upstream skills

- `setup-landing-zone` — the landing volume the file sits in.
- `bootstrap-datasets-repo` — the datasets repo and its rules.

## Prerequisites

- [ ] `setup-local-env` done since `duckdb`, `pyyaml` and `jsonschema` joined its requirements.
- [ ] The Databricks workspace login works and can read the landing volume (`manage-auth`; the
      user is in the domain's reader, writer or owner group).
- [ ] The datasets repo is checked out (`bootstrap-datasets-repo`).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Fetch the file
- [ ] Step 2: Profile it
- [ ] Step 3: Gather the answers
- [ ] Step 4: Write the contract
- [ ] Step 5: Open the pull request
- [ ] Step 6: Validate
```

### Step 1: Fetch the file

```
bash ${CLAUDE_SKILL_DIR}/draft.sh fetch <env> <domain> <source> <dataset> [file]
```

Downloads the newest file (or the one named) to a local scratch folder and prints its path. It
is read-only: the file stays in the landing folder for the loader.

### Step 2: Profile it

```
bash ${CLAUDE_SKILL_DIR}/draft.sh profile <local file> <csv|json|parquet> [delimiter=; ...] > <scratch>/profile.json
```

Show the user a compact table of the profile: each column's suggested name, type, nulls,
classification, and any `warnings`, plus the row count and candidate keys. Point out the cases
that matter:

- **Renamed columns.** A header that is not snake case (`Customer ID`) becomes a snake-case
  column with a `sourceColumn` mapping.
- **Dates kept as strings.** Non-ISO dates stay strings so Spark can load them.
- **PII hints.** Columns the profile flags as likely personal data.

### Step 3: Gather the answers

Ask the questions in Inputs, then write `<scratch>/answers.json` in the shape of
`answers.example.json`. Per-column `physical_type` / `logical_type` overrides are allowed, e.g.
`decimal(12,2)` for money that DuckDB read as `double`. Show the user the answers before writing.

### Step 4: Write the contract

```
bash ${CLAUDE_SKILL_DIR}/draft.sh write <scratch>/profile.json <scratch>/answers.json
bash ${CLAUDE_SKILL_DIR}/draft.sh lint
```

`write` checks the contract with the datasets repo's own rules (the standard, and the ODCS JSON
schema) and writes nothing if they fail. Fix the answers and re-run. It refuses to overwrite an
existing contract.

### Step 5: Open the pull request

```
bash ${CLAUDE_SKILL_DIR}/draft.sh pr <domain> <source>_<dataset>
```

This creates the branch `contract/<domain>-<name>` from `origin/main`, commits only the
contract, pushes, and opens the PR. Set `COMMIT_TRAILER` / `PR_FOOTER` for attribution lines.

### Step 6: Validate

Wait for the PR's `validate` check. It must pass: the unit tests, the contract lint (ODCS schema
plus the standard) and `bundle validate`. If it fails, fix the contract on the branch and push.

## Outputs

### Files changed

- `<datasets-repo>/datasets/<domain>/<source>_<dataset>/contract.odcs.yaml` — the contract; committed
  through the PR.
- Scratch only, never committed: the downloaded file, `profile.json`, `answers.json`.

### Report to the user

- The PR link and the `validate` result.
- A table of the columns: name, type, required, key, classification.
- Every default you chose without an explicit answer, so the user can correct it in the PR.
- What comes next: `deploy-data-contract`.

## Verification

- `gh pr checks <n> --repo <datasets repo>` shows `validate` passing.
- `python3 <datasets-repo>/scripts/check_contracts.py` prints `PASS` for the new dataset folder.
- The contract's `customProperties.landingPath` is the folder the file was fetched from, with
  `${env}` in place of the environment.

## Rules

### Always

- Pin the contract to the datasets repo's `ODCS_VERSION`; write it only through `draft.py write`.
- Redact examples of `confidential` and `restricted` columns; the repo may be public.
- Start contracts with `status: draft` and `version: 1.0.0`.
- Ask the user to confirm column descriptions and classifications; never present guesses as
  facts.

### Never

- Move, delete or rewrite the landed file.
- Overwrite an existing contract; a change is a versioned PR (standard, section 5).
- Commit the downloaded file, the profile or the answers.

## Known issues

- **The file is downloaded whole.** Very large files are slow to fetch. Fetch a smaller sample
  of the same feed when one exists.
- **DuckDB picks the types.** Money often comes back as `double`, so override it with
  `physical_type: decimal(p,s)` in the answers.
- **Candidate keys come from one file.** The loader checks key uniqueness on every file anyway.

## References

- [`docs/dataset-standard.md`](../../../docs/dataset-standard.md) — mandatory fields, load types.
- [ODCS v3.2.0](https://bitol-io.github.io/open-data-contract-standard/) — the contract format.
- `deploy-data-contract` — next: the dataset's `pipeline.py` and `job.yml`, and the first load.
