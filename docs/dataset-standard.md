# Dataset standard

How datasets get onto the platform. It is binding for the data-layer skills (`setup-landing-zone`,
`bootstrap-datasets-repo`, `draft-data-contract`, `deploy-data-contract`). Names follow
[`naming-conventions.md`](naming-conventions.md).

## 1. Dataset types

| Type | Source | Defined by | Status |
|---|---|---|---|
| **Standard** | One file feed per dataset, landed in a bucket | An ODCS data contract; its `pipeline.py` is the shared entrypoint, never hand-written | In scope |
| Curated | Built from standard datasets (joins, business logic) | Contract plus transformation code | Later |

A standard dataset is a file load. It is always loaded the same way, by one generic pipeline,
from what its contract says. The pipeline reads each file with the reader for its format (CSV,
JSON, Parquet), then applies the same checks and load types to all of them.

## 2. Where things live

| What | Where |
|---|---|
| Landing files | `s3://<catalog bucket>/landing/<source>/<dataset>/`, which is the Unity Catalog external volume `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/` |
| Processed files | `/Volumes/<env>_<domain>/landing/files/_archive/<source>/<dataset>/<load date>/` |
| Rejected files | `/Volumes/<env>_<domain>/landing/files/_rejected/<source>/<dataset>/<load date>/` |
| Dataset folder | `datasets/<domain>/<source>_<dataset>/` in the standard-datasets repo: `contract.odcs.yaml`, `pipeline.py`, `job.yml`, `smoke/` |
| Table | `<env>_<domain>.standard.<source>_<dataset>` |

- **Platform side (infra repo, Terraform).** The catalog `<env>_<domain>` with schemas `landing`
  and `standard`, the landing external location and the external volume `files`. The landing
  location sits beside the catalog's managed storage root (`s3://<bucket>/<catalog>/`), not
  inside it, because Unity Catalog does not allow an external volume to overlap managed storage.
  It reuses the catalog's bucket and storage credential.
- **Data side (standard-datasets repo, Asset Bundle).** Tables, the generic loader
  (`src/standard_ingest/`), and one folder per dataset holding everything about it.
  The repo is found through `scripts/lib/repos.sh` (`DATASETS_REPO_URL` / `DATASETS_REPO_DIR` in
  `.env`; default `<infra repo name>-standard-datasets` next to the accelerator).
- `<source>` and `<dataset>` are lower snake case (`crm`, `customers`), so the table is
  `crm_customers`.

## 3. The contract

Each standard dataset has exactly one contract in the [Open Data Contract Standard
(ODCS)](https://bitol-io.github.io/open-data-contract-standard/) v3 format, pinned to **v3.2.0**
(`ODCS_VERSION` in the datasets repo's `src/standard_ingest/contract.py`; CI checks every contract
against that version's published JSON schema, kept in the repo's `schema/`). The contract is the only definition of
the dataset: its table, pipeline, quality checks and grants are all derived from it.

**Mandatory fields** (`draft-data-contract` fills them, lint enforces them):

| Field | Rule |
|---|---|
| `apiVersion`, `kind: DataContract` | as pinned |
| `id` | UUID, never changes |
| `name` | `<source>_<dataset>` |
| `version` | semantic version; see section 5 |
| `status` | `draft` until first deployed to prod, then `active`; `deprecated` / `retired` to remove |
| `domain`, `dataProduct` | `<domain>`, `<source>` |
| `description` | `purpose`, `usage`, `limitations` |
| `schema[0]` | one object; `name` = `<source>_<dataset>`, `physicalName` = `standard.<source>_<dataset>`, `physicalType: table` |
| `schema[0].properties[]` | per column: `name`, `logicalType`, `physicalType`, `required`, `primaryKey` (+ `primaryKeyPosition`), `unique`, `classification` (`public` / `internal` / `confidential` / `restricted`; PII is at least `confidential`), `description`, `examples` |
| `quality[]` | at least: row count > 0; not null on every `required` column; uniqueness on the primary key |
| `servers[]` | one per environment: `type: databricks`, `environment`, `catalog`, `schema: standard`; `host` optional (the deploy target supplies it, and the repo may be public) |
| `team` | `{name, members}`; members include an `owner` and a `steward`, by GitHub login |
| `roles[]` | access as the existing groups `acl_<env>_<domain>_<reader/writer/owner>` |
| `support` | where consumers ask questions |
| SLA properties | `frequency` (how often a file is expected) and `latency` (file landed → table updated) |
| `customProperties` | the load settings below |

A column whose name in the file is not lower snake case keeps a snake-case `name` and records the
file's header as `customProperties: [{property: sourceColumn, value: "<header>"}]`; the loader
matches the file by that header. Examples of `confidential` and `restricted` columns are never
copied from a file.

**Load settings** (`customProperties`, keys are the accelerator's):

| Property | Values |
|---|---|
| `landingPath` | `/Volumes/${env}_<domain>/landing/files/<source>/<dataset>/`, with the literal token `${env}`, which the loader replaces per target |
| `fileFormat` | `csv`, `json`, `parquet` |
| `fileOptions` | format options, e.g. `header`, `delimiter`, `encoding` |
| `loadType` | `full`, `append` or `merge`; see section 4 |
| `schemaEvolution` | `fail` (default), `addNewColumns`, `rescue` |

## 4. Load types

| `loadType` | Each new file |
|---|---|
| `full` | replaces the table's contents |
| `append` | adds its rows |
| `merge` | upserts on the contract's `primaryKey` columns (required, and checked for uniqueness in the file before writing) |

- A file that fails the contract (schema, a required column null, a primary key that is not
  unique) is moved to `_rejected/`, and the table is left unchanged.
- A good file is moved to `_archive/` after the write.

## 5. Changing a contract

| Change | Version bump | Path |
|---|---|---|
| Descriptions, tags, quality thresholds, SLA, roles | patch | PR |
| New nullable column | minor | PR; `schemaEvolution` decides how existing files load |
| Removing or renaming a column, changing a type or the primary key, `loadType` change | major | PR, reviewed by the domain owner; may need a backfill |

Every change goes through a pull request in the standard-datasets repo. CI lints the contract
and validates the bundle, and deploying to `prod` waits for the `production` environment
approval, the same gate as Terraform applies.

## 6. Deploying

The standard-datasets repo is a Databricks Asset Bundle with three targets:

| Target | Who deploys | What it is |
|---|---|---|
| `personal` | a person, locally | development mode: resources prefixed with the person's name, triggers paused |
| `dev` | CI, on merge to `main` | the shared dev copy |
| `prod` | CI, after `dev`, behind the `production` environment approval | the shared prod copy |

- **Shared targets run as the CI service principal.** `dev` and `prod` live in its home folder
  and their jobs run as it, so there is one copy per workspace and nobody else can change the
  code that runs. A person deploying `-t dev` from a laptop fails by design.
- **No host in the repo.** `databricks.yml` holds no workspace host. CI reads it from the
  `DATABRICKS_HOST` variable (repo level, or per GitHub environment); locally it comes from
  `.env` or a CLI profile.
- **One job per dataset, defined in its folder.** `datasets/<domain>/<table>/job.yml` is a
  serverless job named `standard_<domain>_<table>_loader`, triggered when a file lands in that
  dataset's landing folder. It runs the folder's `pipeline.py` with the folder's
  `contract.odcs.yaml`. A bad file in one feed fails only that feed's run.
- **`pipeline.py` holds no logic.** It is the same entrypoint in every folder (the repo's
  `templates/dataset/pipeline.py`, kept identical by CI) and hands the contract to
  `src/standard_ingest/`. That loads files one at a time, moves each to `_archive/` or
  `_rejected/` (section 4), and logs every file to `<env>_<domain>.landing.load_log`. A new
  need becomes a contract option in the framework, so every dataset gets it.
  `deploy-data-contract` writes both files from the repo's `templates/dataset/`.
- **A rejected file fails the run, once.** The load task has no retries and serverless
  auto-optimization off: a retry would find the file already moved to `_rejected/` and report
  success. The job definition sets no `pause_status`, so `personal` copies stay paused.
- **Tested at three levels.** Every PR runs the unit tests: contract rules, the pipeline's
  read/cast/check/move logic on a local Spark, and guards on each dataset folder (`pipeline.py`
  is the shared one; `job.yml` is the template, with the settings above). After every `dev`
  deploy, `scripts/smoke.sh dev` lands each dataset's `smoke/{loaded,rejected}/` fixtures and
  checks where each ended up.
- **The CI identity is least privilege.** It has workspace USER access, set through Terraform
  `user_service_principals`, and data access through the domain's `acl_<env>_<domain>_writer`
  group. It is never a workspace or account admin.
