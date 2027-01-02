# Standard datasets

File-loaded datasets for this Databricks platform, defined by ODCS data contracts and deployed
as a Databricks Asset Bundle. Scaffolded and kept in sync by the accelerator
(`bootstrap-datasets-repo`); the rules are in [`docs/dataset-standard.md`](docs/dataset-standard.md).

## How a dataset gets here

1. A file lands in `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/`.
2. The accelerator's `draft-data-contract` profiles it and opens a PR adding
   `datasets/<domain>/<source>_<dataset>/contract.odcs.yaml`.
3. `deploy-data-contract` adds the dataset's `pipeline.py`, `job.yml` and smoke fixtures to the
   same folder; merging deploys it.
4. The dataset's job loads each new file into `<env>_<domain>.standard.<source>_<dataset>`: a
   file that breaks its contract goes to `_rejected/` with the reason, a good one to `_archive/`.
   Every file is logged in `<env>_<domain>.landing.load_log`.

## Layout

| Path | What |
|---|---|
| `datasets/<domain>/<table>/` | Everything about one dataset: `contract.odcs.yaml`, `pipeline.py`, `job.yml`, `smoke/` ([`datasets/README.md`](datasets/README.md)) |
| `src/standard_ingest/` | The one pipeline: `pipeline.py` (job entry), `readers.py` (one reader per file format), `loader.py` (checks, load types, file moves; Spark), `contract.py` (rules; no Spark) |
| `templates/dataset/` | The `pipeline.py` and `job.yml` every dataset folder gets |
| `databricks.yml` | The bundle (includes every `datasets/*/*/job.yml`); targets `personal` (local), `dev` and `prod` (CI only). Hosts come from the environment, not this file |
| `scripts/check_contracts.py` | Dataset lint (contract plus folder layout), run in CI |
| `scripts/smoke.sh` | Post-deploy smoke test on the real workspace |

## CI

- **Pull request** (`validate`, required): unit tests (local Spark included), dataset lint,
  `bundle validate -t dev`.
- **Merge to main** (`deploy`): deploys `dev` and runs the smoke test there; deploys `prod` behind the `production`
  environment's reviewer once `PROD_DEPLOY` is `true`.

CI signs in to Databricks with GitHub OIDC (repo variables `DATABRICKS_HOST`,
`DATABRICKS_CLIENT_ID`); no secret is stored.

## Local

```bash
# Python, Java and the Databricks CLI at the versions in tool-versions (what CI uses).
pip install --require-hashes -r requirements-dev.txt && pip install --no-deps -e .
python -m pytest -q && python scripts/check_contracts.py   # Spark tests skip without Java 17
databricks bundle deploy -t personal   # your own copy: names prefixed, triggers paused
```

`requirements-dev.txt` is the hashed lock of `pyproject.toml`'s `dev` and `spark` extras. After
changing a dependency in `pyproject.toml`, regenerate it under the pinned Python with pip-tools:
`pip-compile --generate-hashes --strip-extras --no-emit-index-url --extra dev --extra spark -o requirements-dev.txt pyproject.toml`.

### Dev container

`.devcontainer/` is a Linux (Ubuntu 24.04) image with the Python, Java and Databricks CLI from
`tool-versions` and the packages from `requirements-dev.txt`, so local runs match CI, Spark tests
included. It needs a container runtime (on macOS: `brew install colima docker docker-buildx
devcontainer`, then `colima start --cpu 4 --memory 6`). Open the folder in VS Code and choose
"Reopen in Container", or:

```bash
devcontainer up --workspace-folder .
devcontainer exec --workspace-folder . make check     # make help lists the rest
make login HOST=https://<workspace-host>              # once, optional; on the host, not in the container
```

`make check` needs no login. `make login` runs on the host: it borrows port 8020 for the browser
callback only while it runs, and keeps the token in a Docker volume that every repo's dev
container shares and that survives rebuilds.

`dev` and `prod` deploy only from CI, as the CI service principal (its home folder holds the
bundle and its jobs run as it), so there is one shared copy per workspace.
