---
name: deploy-data-contract
description: Deploys a merged ODCS contract to Databricks by adding the shared pipeline.py and a file-arrival job.yml to its dataset folder in the standard-datasets repo, through a pull request whose merge makes CI deploy dev, then proves the first load. Use when a contract is merged and its files should load, or the user asks to deploy, run, or check a dataset's loader. Not for writing the contract (use draft-data-contract).
metadata:
  layer: data
  kind: capability
  risk: writes-infra
  requires: [manage-auth, setup-landing-zone, bootstrap-datasets-repo, manage-catalog-access, draft-data-contract]
---

# Deploy data contract

## Goal

A dataset with a merged contract gets its own serverless job, `standard_<domain>_<table>_loader`.
Everything about it sits in one folder of the standard-datasets repo:

```
datasets/<domain>/<table>/
  contract.odcs.yaml   # from draft-data-contract
  pipeline.py          # the shared entrypoint, identical in every folder
  job.yml              # this dataset's job
  smoke/{loaded,rejected}/
```

CI deploys it as the datasets repo's service principal. A file landing in
`/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/` starts the job. The job runs
`pipeline.py` on the contract, which hands it to the shared framework (`src/standard_ingest/`).
The framework reads the file with the reader for its format and loads it into
`<env>_<domain>.standard.<table>` (that is, `<env>_<domain>.standard.<source>_<dataset>`). It archives or rejects the file and logs it to
`<env>_<domain>.landing.load_log`.

## When to use

### Use when

- A dataset's contract is merged and its files should start loading.
- The user asks to deploy, run, or check the loader for a dataset.
- A load needs checking: what loaded, what was rejected and why.

### Do not use when

- There is no contract yet — use `draft-data-contract`.
- The domain has no landing volume — use `setup-landing-zone`.
- The dataset is already deployed and only its contract changed: the next CI deploy picks it up.
  Use only Step 6 to check the next load.

## Inputs

### From the user

- **Domain and table** — lower snake case, e.g. `sales` and `crm_customers`; the folder
  `datasets/<domain>/<table>/` must hold the merged `contract.odcs.yaml`.
- **Environment to check** — default `dev`. `prod` deploys only when the datasets repo variable
  `PROD_DEPLOY` is `true`, after the `production` approval.
- **Personal test first?** — default yes for a new dataset (Step 3).
- **Smoke fixtures** — one file that must load and one that must be rejected; default: derive
  them from the file that was profiled, with one fictional sentinel row.

### From the repo

- The datasets repo (`scripts/lib/repos.sh`): `templates/dataset/{pipeline.py,job.yml}` (what
  every dataset folder gets), `databricks.yml` (targets; includes every `datasets/*/*/job.yml`),
  `src/standard_ingest/pipeline.py`, `src/standard_ingest/readers.py`,
  `src/standard_ingest/loader.py`, and the dataset's folder.
- `<infra-repo>/infrastructure/groups.auto.tfvars` — the domain's writer group.

### From upstream skills

- `bootstrap-datasets-repo` — the bundle, CI, and the datasets service principal (its app ID is
  the datasets repo variable `DATABRICKS_CLIENT_ID`).
- `manage-catalog-access` — the domain's writer group, and the principal's workspace
  entitlement.
- `draft-data-contract` — the merged contract.

## Prerequisites

- [ ] The landing volume exists and the contract is merged on `main`.
- [ ] The datasets service principal is assigned to the workspace (`user_service_principals`)
      with `workspace_access` (`entitlements.auto.tfvars`).
- [ ] It is a member of `acl_<env>_<domain>_writer` (`member_service_principals`, Step 1).
- [ ] The local Databricks login works (`manage-auth`). `run` needs CAN_MANAGE_RUN on the job or
      workspace admin. `status` needs a SQL warehouse.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Give the service principal data access
- [ ] Step 2: Write the dataset's pipeline and job
- [ ] Step 3: Test it in your personal copy
- [ ] Step 4: Open the pull request
- [ ] Step 5: Merge; CI deploys dev
- [ ] Step 6: Prove the first load
```

### Step 1: Give the service principal data access

The job runs as the datasets service principal, so that principal must be able to write the
catalog. Use `manage-catalog-access` to add its application ID to the domain writer group's
`member_service_principals`, one infra PR. Skip this step if it is already a member, which it is
for every later dataset of the same domain.

### Step 2: Write the dataset's pipeline and job

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh job <domain> <table>
```

Copies `pipeline.py` and fills in `job.yml` from the datasets repo's `templates/dataset/`;
existing files are kept. The job has a file-arrival trigger on the dataset's own landing folder,
one run at a time with queueing, no retries, and serverless auto-optimization off (see Known
issues). Never edit `pipeline.py`: CI fails a folder whose `pipeline.py` differs from the
template. A new loading need becomes a contract option in `src/standard_ingest/`, so every
dataset gets it.

Then add the smoke fixtures: `datasets/<domain>/<table>/smoke/loaded/<file>` (must load) and
`smoke/rejected/<file>` (must be rejected, e.g. a bad date). Rows in the `loaded` file land in
the dev table on every deploy, so use one fictional sentinel key that a `merge` rewrites in place.

### Step 3: Test it in your personal copy

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh personal
```

This deploys the bundle to the `personal` target (development mode, which pauses the trigger),
under the user's own login. Land a test file, then start the personal job from the workspace UI
or with `databricks jobs run-now`. When done, run `databricks bundle destroy -t personal`. The
personal copy uses `env: dev`, so it writes the **shared** dev tables and the shared job may grab
the same file (Known issues). Use fictional rows only.

### Step 4: Open the pull request

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh pr <domain> <table>
```

This creates the branch `deploy/<domain>-<table>` from `origin/main` and commits the folder's
`pipeline.py`, `job.yml` and `smoke/`. It pushes and opens the PR. Set `COMMIT_TRAILER` /
`PR_FOOTER` for attribution lines. Wait for the `validate` check: unit tests (including the
folder guards), the dataset lint, and `bundle validate -t dev` as the service principal.

### Step 5: Merge; CI deploys dev

Merging starts the datasets repo's `deploy` workflow: job `dev` deploys the bundle as the
service principal and then runs `scripts/smoke.sh dev`. Job `prod` runs only when
`PROD_DEPLOY` is `true` and after its approval. Confirm the job exists, unpaused, running as the
service principal:

```
databricks jobs list --name standard_<domain>_<table>_loader
```

### Step 6: Prove the first load

The smoke step in the `deploy` workflow is the first proof: each fixture must show `PASS`. To
load a real file, land it in `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/`. The
trigger starts the job within about a minute. Or start it now with:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh run <env> <domain> <table>
bash ${CLAUDE_SKILL_DIR}/deploy.sh status <env> <domain> [<table>]
```

`status` shows the last `load_log` rows (with reject reasons), each deployed table's row count,
and the landing, `_archive` and `_rejected` folders. A run fails, without retrying, when any file
is rejected. The file and a `.reason.txt` are then in `_rejected/<source>/<dataset>/<date>/`.
Check fixtures before pushing with `DATABRICKS_CONFIG_PROFILE=<profile> bash scripts/smoke.sh dev`
in the datasets repo.

## Outputs

### Files changed

- `<datasets-repo>/datasets/<domain>/<table>/pipeline.py` and `job.yml` — committed through the
  PR.
- `<datasets-repo>/datasets/<domain>/<table>/smoke/{loaded,rejected}/` — smoke fixtures;
  committed.
- `<infra-repo>/infrastructure/groups.auto.tfvars` — the writer group's
  `member_service_principals` (Step 1, via `manage-catalog-access`).

### Report to the user

- The PR link, `validate` result, and the `deploy` workflow result, including each smoke fixture.
- The deployed job: ID, trigger path, run-as identity, pause status.
- The first load: rows loaded, files archived or rejected with reasons.

## Verification

- `databricks jobs get <id>` shows `run_as` = the datasets service principal, the trigger
  `UNPAUSED` on `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/`, `max_retries: 0`.
- `deploy.sh status <env> <domain> <table>` shows a `loaded` row in `load_log` for the landed
  file, the table's count matches, and the landing folder is empty.
- `DESCRIBE TABLE EXTENDED` shows `contract.id` and `contract.version` in the table properties.
- The datasets repo's `deploy` workflow shows `PASS` for every smoke fixture after the merge.
- `tests/test_datasets.py` passes: `pipeline.py` is the shared one and `job.yml` is the template
  for this contract; the PR's `validate` check runs it on every dataset folder.

## Rules

### Always

- Deploy the shared `dev` and `prod` targets only from CI, as the service principal.
- One job per dataset, in its folder; write `pipeline.py` and `job.yml` only from
  `templates/dataset/`.
- Keep `max_retries: 0` and `disable_auto_optimization: true` on the load task.
- Give every deployed dataset one `loaded` and one `rejected` smoke fixture.
- Destroy the personal copy after testing.

### Never

- Run `bundle deploy -t dev` or `-t prod` locally.
- Put logic in a dataset's `pipeline.py`, or hand-edit its `job.yml` away from the template.
- Set `pause_status` in the job definition.
- Grant the service principal more than the domain's writer group, or make it a workspace admin.
- Land real or personal data in a test; both repos are public and the tables are shared.

## Known issues

- **Serverless retries hide rejects.** Serverless auto-optimization retries a failed task by
  itself, so the second attempt finds the file already moved and "succeeds". The template sets
  `max_retries: 0` and `disable_auto_optimization: true`. Check it with
  `databricks jobs get-run <id> --include-history`.
- **`sys.exit(0)` fails a serverless Python task.** The kernel reports any `SystemExit` as a
  failure. `standard_ingest.pipeline.run_job` never exits; it raises only when files were
  rejected.
- **An explicit `pause_status: UNPAUSED` keeps the personal trigger live.** Development mode
  pauses only triggers whose status is unset, so the template leaves it out.
- **The personal target writes the shared dev tables.** It runs with `env: dev`. Use fictional
  files, and expect them in dev's `load_log`. A file landed for a personal run also triggers the
  shared dev job. Both merge it, and one fails with `ConcurrentAppendException` (seen in testing).
- **A smoke run fails the loader run on purpose.** The `rejected` fixture makes the run right
  after each dev deploy end as failed. The smoke step's result is what counts.
- **File-arrival triggers are limited per workspace.** One job per dataset means one trigger per
  dataset. Databricks caps file-arrival triggers per workspace; the cap is higher when file events
  are enabled on the external location. Check the current limit before onboarding many datasets.
- **A new trigger ignores files already there.** A trigger created by a deploy treats files that
  were in the folder when it first looked as old, so the smoke files landed right after the first
  deploy never start a run. `smoke.sh` waits `SMOKE_TRIGGER_WAIT` (180 s), then starts the job
  directly and says so. Later deploys go through the trigger.

## References

- [`docs/dataset-standard.md`](../../../docs/dataset-standard.md) — dataset folders, targets, CI
  identity, load types, landing layout.
- [Databricks file arrival triggers](https://docs.databricks.com/aws/en/jobs/file-arrival-triggers)
- [Asset Bundle deployment modes](https://docs.databricks.com/aws/en/dev-tools/bundles/deployment-modes)
- `draft-data-contract` — the contract this deploys.
