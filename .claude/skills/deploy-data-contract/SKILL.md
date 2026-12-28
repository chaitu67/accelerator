---
name: deploy-data-contract
description: Deploys a domain's merged ODCS contracts to Databricks as a file-arrival loader job in the standard-datasets bundle, through a pull request whose merge makes CI deploy dev, then proves the first load. Use when a contract is merged and its files should load, or the user asks to deploy, run, or check a domain's loader. Not for writing the contract (use draft-data-contract).
metadata:
  layer: data
  kind: capability
  risk: writes-infra
  requires: [manage-auth, setup-landing-zone, bootstrap-datasets-repo, manage-catalog-access, draft-data-contract]
---

# Deploy data contract

## Goal

A domain with merged contracts gets one serverless job, `standard_<domain>_loader`, defined in
`<datasets-repo>/resources/<domain>.job.yml` and deployed by CI as the datasets repo's service
principal. A file landing under `/Volumes/<env>_<domain>/landing/files/` starts it. It loads
each file into `<env>_<domain>.standard.<source>_<dataset>` as the contract says, archives or
rejects the file, and logs it to `<env>_<domain>.landing.load_log`. One job serves every
contract in the domain. A new contract in a domain that already has a job needs no new job.

## When to use

### Use when

- The domain's first contract is merged and its files should start loading.
- The user asks to deploy, run, or check the loader for a domain.
- A load needs checking: what loaded, what was rejected and why.

### Do not use when

- There is no contract yet — use `draft-data-contract`.
- The domain has no landing volume — use `setup-landing-zone`.
- The domain already has a job and a new contract was merged: the next CI deploy picks it up.
  Use only Step 6 to check the first load.

## Inputs

### From the user

- **Domain** — lower snake case, e.g. `sales`; must have `contracts/<domain>/`.
- **Environment to check** — default `dev`. `prod` deploys only when the datasets repo variable
  `PROD_DEPLOY` is `true`, after the `production` approval.
- **Personal test first?** — default yes for a new domain (Step 3).

### From the repo

- `.claude/skills/deploy-data-contract/templates/domain.job.yml` — the job template.
- The datasets repo (`scripts/lib/repos.sh`): `databricks.yml` (targets), `src/load_domain.py`,
  `src/standard_ingest/loader.py`, `contracts/<domain>/`.
- `<infra-repo>/infrastructure/groups.auto.tfvars` — the domain's writer group.

### From upstream skills

- `bootstrap-datasets-repo` — the bundle, CI, and the datasets service principal (its app ID is
  the datasets repo variable `DATABRICKS_CLIENT_ID`).
- `manage-catalog-access` — the domain's writer group, and the principal's workspace
  entitlement.
- `draft-data-contract` — the merged contracts.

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
- [ ] Step 2: Write the domain's job
- [ ] Step 3: Test it in your personal copy
- [ ] Step 4: Open the pull request
- [ ] Step 5: Merge; CI deploys dev
- [ ] Step 6: Prove the first load
```

### Step 1: Give the service principal data access

The job runs as the datasets service principal, so that principal must be able to write the
catalog. Use `manage-catalog-access` to add its application ID to the domain writer group's
`member_service_principals`, one infra PR. Skip this step if it is already a member.

### Step 2: Write the domain's job

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh job <domain>
```

Writes `resources/<domain>.job.yml` from the template; an existing file is kept. The job has a
file-arrival trigger on the landing volume, one run at a time with queueing, no retries, and
serverless auto-optimization off (see Known issues).

### Step 3: Test it in your personal copy

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh personal
```

This deploys the bundle to the `personal` target (development mode, which pauses the trigger),
under the user's own login. Land a test file, then start the personal job from the workspace UI
or with `databricks jobs run-now`. When done, run `databricks bundle destroy -t personal`. The
personal copy uses `env: dev`, so it writes the **shared** dev tables (Known issues). Use
fictional rows only.

### Step 4: Open the pull request

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh pr <domain>
```

This creates the branch `deploy/<domain>-loader` from `origin/main`, commits only the job file,
pushes, and opens the PR. Set `COMMIT_TRAILER` / `PR_FOOTER` for attribution lines. Wait for the
`validate` check, which ends with `bundle validate -t dev` as the service principal.

### Step 5: Merge; CI deploys dev

Merging starts the datasets repo's `deploy` workflow: job `dev` deploys the bundle as the
service principal, and job `prod` runs only when `PROD_DEPLOY` is `true` and after its approval.
Confirm the job exists, unpaused, running as the service principal:

```
databricks jobs list --name standard_<domain>_loader
```

### Step 6: Prove the first load

Land a file in `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/`. The trigger
starts the job within about a minute. Or start it now with:

```
bash ${CLAUDE_SKILL_DIR}/deploy.sh run <env> <domain>
bash ${CLAUDE_SKILL_DIR}/deploy.sh status <env> <domain>
```

`status` shows the last `load_log` rows (with reject reasons), each table's row count, and the
landing, `_archive` and `_rejected` folders. A run fails, without retrying, when any file is
rejected. The file and a `.reason.txt` are then in
`_rejected/<source>/<dataset>/<date>/`.

Then add the dataset's smoke fixtures, so every later dev deploy re-proves it: one file that
must load and one that must be rejected, in
`<datasets-repo>/tests/smoke/<domain>/<source>/<dataset>/{loaded,rejected}/`, in the same PR as
the job or a follow-up. Rows in the `loaded` file land in the dev table on every deploy, so use
one fictional sentinel key that a `merge` rewrites in place. Check them before pushing with
`DATABRICKS_CONFIG_PROFILE=<profile> bash scripts/smoke.sh dev` in the datasets repo.

## Outputs

### Files changed

- `<datasets-repo>/resources/<domain>.job.yml` — the job; committed through the PR.
- `<datasets-repo>/tests/smoke/<domain>/<source>/<dataset>/{loaded,rejected}/` — smoke
  fixtures; committed.
- `<infra-repo>/infrastructure/groups.auto.tfvars` — the writer group's
  `member_service_principals` (Step 1, via `manage-catalog-access`).

### Report to the user

- The PR link, `validate` result, and the `deploy` workflow result.
- The deployed job: ID, trigger path, run-as identity, pause status.
- The first load: rows loaded per table, files archived or rejected with reasons.

## Verification

- `databricks jobs get <id>` shows `run_as` = the datasets service principal, the trigger
  `UNPAUSED` on `/Volumes/<env>_<domain>/landing/files/`, `max_retries: 0`.
- `deploy.sh status <env> <domain>` shows a `loaded` row in `load_log` for the landed file, the
  table's count matches, and the landing folder is empty.
- `DESCRIBE TABLE EXTENDED` shows `contract.id` and `contract.version` in the table properties.
- The datasets repo's `deploy` workflow shows `PASS` for every smoke fixture after the merge.
- `tests/test_resources.py` passes: the PR's `validate` check runs it on every job file.

## Rules

### Always

- Deploy the shared `dev` and `prod` targets only from CI, as the service principal.
- One job per domain; adding a contract never adds a job.
- Keep `max_retries: 0` and `disable_auto_optimization: true` on the load task.
- Destroy the personal copy after testing.

### Never

- Run `bundle deploy -t dev` or `-t prod` locally.
- Set `pause_status` in the job definition.
- Grant the service principal more than the domain's writer group, or make it a workspace admin.
- Land real or personal data in a test; both repos are public and the tables are shared.

## Known issues

- **Serverless retries hide rejects.** Serverless auto-optimization retries a failed task by
  itself, so the second attempt finds the file already moved and "succeeds". The template sets
  `max_retries: 0` and `disable_auto_optimization: true`. Check it with
  `databricks jobs get-run <id> --include-history`.
- **`sys.exit(0)` fails a serverless Python task.** The kernel reports any `SystemExit` as a
  failure. `load_domain.py` never exits; it raises only when files were rejected.
- **An explicit `pause_status: UNPAUSED` keeps the personal trigger live.** Development mode
  pauses only triggers whose status is unset, so the template leaves it out.
- **The personal target writes the shared dev tables.** It runs with `env: dev`. Use fictional
  files, and expect them in dev's `load_log`.
- **A smoke run fails the loader run on purpose.** The `rejected` fixture makes the run right
  after each dev deploy end as failed. The smoke step's result is what counts.
- **Moving files re-fires the trigger.** Archiving or rejecting a file changes the volume and
  can start one more run, which finds nothing to load and ends quickly.

## References

- [`docs/dataset-standard.md`](../../../docs/dataset-standard.md) — targets, CI identity, load
  types, landing layout.
- [Databricks file arrival triggers](https://docs.databricks.com/aws/en/jobs/file-arrival-triggers)
- [Asset Bundle deployment modes](https://docs.databricks.com/aws/en/dev-tools/bundles/deployment-modes)
- `draft-data-contract` — the contract this deploys.
