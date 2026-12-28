# Dataset standard

How datasets get onto the platform. It is binding for the data-layer skills (`setup-landing-zone`,
`bootstrap-datasets-repo`, `draft-data-contract`, `deploy-data-contract`). Names follow
[`naming-conventions.md`](naming-conventions.md).

## 1. Dataset types

| Type | Source | Defined by | Status |
|---|---|---|---|
| **Standard** | One file feed per dataset, landed in a bucket | An ODCS data contract; no hand-written pipeline code | In scope |
| Curated | Built from standard datasets (joins, business logic) | Contract plus transformation code | Later |

A standard dataset is a file load. It is always loaded the same way, by one generic pipeline,
from what its contract says.

## 2. Where things live

| What | Where |
|---|---|
| Landing files | `s3://<catalog bucket>/landing/<source>/<dataset>/`, which is the Unity Catalog external volume `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/` |
| Processed files | `/Volumes/<env>_<domain>/landing/files/_archive/<source>/<dataset>/<load date>/` |
| Rejected files | `/Volumes/<env>_<domain>/landing/files/_rejected/<source>/<dataset>/<load date>/` |
| Contract | `contracts/<domain>/<source>_<dataset>.odcs.yaml` in the standard-datasets repo |
| Table | `<env>_<domain>.standard.<source>_<dataset>` |

- **Platform side (infra repo, Terraform).** The catalog `<env>_<domain>` with schemas `landing`
  and `standard`, the landing external location and the external volume `files`. The landing
  location sits beside the catalog's managed storage root (`s3://<bucket>/<catalog>/`), not
  inside it, because Unity Catalog does not allow an external volume to overlap managed storage.
  It reuses the catalog's bucket and storage credential.
- **Data side (standard-datasets repo, Asset Bundle).** Tables, the generic pipeline and jobs.
  The repo is found through `scripts/lib/repos.sh` (`DATASETS_REPO_URL` / `DATASETS_REPO_DIR` in
  `.env`; default `<infra repo name>-standard-datasets` next to the accelerator).
- `<source>` and `<dataset>` are lower snake case (`crm`, `customers`), so the table is
  `crm_customers`.

## 3. The contract

Each standard dataset has exactly one contract in the [Open Data Contract Standard
(ODCS)](https://bitol-io.github.io/open-data-contract-standard/) v3 format. The exact v3.x
version is pinned in `draft-data-contract`'s template. The contract is the only definition of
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
| `servers[]` | one per environment: `type: databricks`, `environment`, `host`, `catalog`, `schema: standard` |
| `team` | owner and steward, with GitHub logins |
| `roles[]` | access as the existing groups `acl_<env>_<domain>_<reader/writer/owner>` |
| `support` | where consumers ask questions |
| SLA properties | `frequency` (how often a file is expected) and `latency` (file landed → table updated) |
| `customProperties` | the load settings below |

**Load settings** (`customProperties`, keys are the accelerator's):

| Property | Values |
|---|---|
| `landingPath` | `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/` (the `<env>` part is replaced per target) |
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

The standard-datasets repo is a Databricks Asset Bundle. Each workspace is a bundle **target**
(`dev`, `prod`), and each target's host and catalog environment are set in `databricks.yml`.
`deploy-data-contract` deploys a contract to the target the user names. CI deploys `prod` on
merge, behind the approval gate. A local deploy is allowed for `dev` only.
