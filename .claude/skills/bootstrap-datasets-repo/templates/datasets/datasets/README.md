# Datasets

One folder per standard dataset, grouped by domain: `datasets/<domain>/<table>/`, where
`<table>` is the contract's `name` (`<source>_<dataset>`) and the table it loads,
`<env>_<domain>.standard.<table>`. Everything about a dataset sits in its folder:

| File | What | Written by |
|---|---|---|
| `contract.odcs.yaml` | The ODCS v3 contract: the only definition of the dataset | `draft-data-contract` |
| `pipeline.py` | The shared entrypoint, identical in every folder: hands the contract to `src/standard_ingest/` | `deploy-data-contract` |
| `job.yml` | The dataset's job, triggered when a file lands in its landing folder | `deploy-data-contract` |
| `smoke/loaded/`, `smoke/rejected/` | Files that must load / must be rejected, landed after every `dev` deploy | `deploy-data-contract` |

A drafted dataset has only its contract; deploying it adds `pipeline.py` and `job.yml` (always
together). Change a contract only through a pull request, bumping its `version`
(`docs/dataset-standard.md`, section 5). Never add logic to `pipeline.py`: a new need becomes a
contract option in the framework, so every dataset gets it. `scripts/check_contracts.py` and
`tests/test_datasets.py` check every folder in CI.

## Smoke fixtures

`scripts/smoke.sh dev` lands each fixture as `smoke_<run id>_<file>` in the folder the dataset's
job watches, then checks it was moved to `_archive/` (`loaded`) or `_rejected/` with a reason
(`rejected`).

- **`loaded` rows are real rows** in the dev table. Keep them fictional and idempotent: one
  sentinel key (e.g. `C-9999`) that a `merge` load rewrites in place each run.
- **A `rejected` fixture fails that job's run on purpose**, so a failed run right after a deploy
  is expected; the smoke result is what counts.
