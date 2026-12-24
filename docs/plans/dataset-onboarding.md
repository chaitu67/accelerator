# Plan: agent-driven file dataset onboarding

Status: draft, 2026-11-16. Nothing built yet.

## Goal

Someone hands over a file-based dataset plus a small set of required facts. Agents take it from
there: profile the file, write the dataset contract, provision any missing platform pieces, generate
the ingestion job, deploy it, prove it loaded, and promote it. Humans approve at two gates only:
the contract PR and the production merge.

## Decisions taken

| Decision | Choice | Why it matters |
|---|---|---|
| Landing zone | S3 landing bucket, one prefix per source/dataset, exposed via a UC external location | Auto Loader reads it incrementally; access governed by Unity Catalog, not bucket policies alone |
| Pipeline build/deploy | Databricks Asset Bundles (DABs) + notebook jobs | Pipeline code is versioned and deployed per env through CI; Terraform stays for platform infra only |
| Medallion depth | Bronze only | Onboarding = land raw, typed-enough, queryable, auditable. Silver/gold are downstream concerns |
| Compute | Serverless jobs | `org-bu1-us-east-1-dev` is a serverless-only workspace; no classic clusters available |

## Current platform state (2026-11-16)

- One workspace: `org-bu1-us-east-1-dev` (serverless, PREMIUM, us-east-1). Empty: no jobs,
  clusters, pipelines; default catalog `org_bu1_us_east_1_dev` only.
- No stg/prod workspaces. "Promotion" is designed in but has nowhere to go until
  `09-environment-setup` creates those tiers.
- Terraform maps for catalogs, groups, grants, volumes are all empty.
- Missing in Terraform entirely: landing bucket, storage credential, external location,
  service principals / `sp_` groups.

## Architecture

```
 source system ──file──▶ s3://<org>-landing-<env>/<source>/<dataset>/<yyyy>/<mm>/<dd>/file.ext
                                   │  (UC external location: landing_<env>)
                                   ▼
             DAB job: ingest_<source>_<dataset>   (serverless, runs as sp, file-arrival trigger)
                                   │  generic notebook: ingest_bronze(contract)
                                   │  Auto Loader, availableNow, schema pinned from contract
                                   ▼
             <env>_<domain>.bronze_<source>.<dataset>        Delta, append-only
               + _source_file, _file_mod_time, _ingested_at, _batch_id, _rescued_data
             <env>_<domain>.bronze_<source>._quarantine      rejected files/rows with reason
             <env>_<domain>.ops.ingestion_log                one row per run per dataset
```

Key behaviours:
- **One generic engine, many contracts.** No per-dataset code. A dataset is a YAML contract; the
  job is generated from it.
- **Schema pinned, drift rescued.** Schema is inferred at onboarding, reviewed, then pinned in the
  contract. New/changed columns land in `_rescued_data` instead of failing the load or silently
  evolving the table; the agent raises a schema-change PR.
- **Bronze checks are file-level, not business rules:** file not empty, header matches contract,
  parse error rate under threshold, row count logged. Failures go to `_quarantine`, never dropped.
- **Idempotent:** Auto Loader checkpoint means re-running never double-loads a file.
- **Formats:** Auto Loader natively handles csv, tsv/delimited, json, parquet, avro, orc, xml,
  text. Excel and fixed-width need an adapter path in the engine (read with pandas/openpyxl or
  substring spec, then write). Phase 3.

## Dataset contract (the single input)

`datasets/<domain>/<source>/<dataset>.yaml`, e.g.:

```yaml
dataset: daily_claims
source_system: payer_portal
domain: claims                   # → catalog <env>_claims
owner: jane.doe@example.com      # business owner, approves contract
steward_group: acl_dev_claims_owner
description: Daily claims extract from payer portal

arrival:
  path_pattern: "payer_portal/daily_claims/{yyyy}/{mm}/{dd}/claims_*.csv"
  cadence: daily                 # daily | hourly | adhoc
  expected_by: "06:00 America/New_York"
  trigger: file_arrival          # file_arrival | schedule

format:
  type: csv
  options: {header: true, delimiter: ",", encoding: UTF-8, quote: '"', multiLine: false}

schema:                          # inferred by profiler, then reviewed and pinned
  - {name: claim_id, type: string, nullable: false, pii: none}
  - {name: member_ssn, type: string, pii: direct}
  - {name: service_date, type: date, format: "yyyy-MM-dd"}
  - {name: amount, type: "decimal(12,2)"}
keys: [claim_id]                 # informational at bronze; used by silver later

quality:
  max_parse_error_pct: 1.0
  min_rows: 1

access:
  readers: [acl_dev_claims_reader]
retention_days: 2555
environments: [dev]              # promotion list; stg/prod added when they exist
```

`schemas/dataset-contract.schema.json` validates it in CI. The contract is the review surface:
the owner signs off on schema, PII tags and access in the PR, not in a chat.

## Required info from the requester (intake)

Minimum the agent must get from a human; everything else it derives from the sample file:

1. A sample file (or S3 path to one), ideally 2+ files to see variance
2. Source system name and owning domain
3. Business owner (who approves the contract)
4. Arrival cadence and expected time
5. Who needs to read it
6. Sensitivity: confirm or correct the profiler's PII guesses

## Agent design

New group in `accelerator`: skills `10-dataset-onboarding`, one lead agent, one specialist.
(Built 2026-11-16. The planned file-profiler agent was dropped: profiling is deterministic, so it
is a script, `10.2-profile-file/profile_file.py`. Subagents can't spawn subagents, so the lead
stops at the review gate and the main thread runs contract-reviewer.)
Follows existing patterns: route-and-guardrail agents, skills own the mechanics, every change
lands as a PR.

| Agent | Role | Model |
|---|---|---|
| **dataset-onboarder** (lead) | Orchestrates intake → contract → provision → generate → deploy → verify. Owns the dataset state machine; never skips a gate | sonnet/opus |
| **contract-reviewer** (specialist) | Adversarial pass on the drafted contract: naming rules, PII missed, types too loose (everything-string), keys not unique in sample, access too broad. Not anchored on the onboarder's reasoning | sonnet |
| infra-deployer (Sloane, existing) | Called when catalog/schema/external location/grants/SP are missing | existing |
| pr-dispatcher (Remy, existing) | Extended to know the bundle repo's workflows | existing |

Skills (`accelerator/.claude/skills/10-dataset-onboarding/`):

| Skill | Does |
|---|---|
| 10.0-manage-dataset-onboarding | Router: new dataset, schema change, re-deploy, retire. Reads contract dir to see what exists |
| 10.1-intake | Collects the six required facts; refuses to proceed without owner + sample |
| 10.2-profile-file | Runs profiler (local Python on sample; Databricks for large files) |
| 10.3-author-contract | Profile + intake → contract YAML; validates against JSON schema |
| 10.4-check-platform-prereqs | Catalog, `bronze_<source>` schema, external location, landing prefix, SP, groups exist? Missing → hand to infra-deployer, wait for that PR |
| 10.5-generate-job | Contract → DAB job resource (the bundle generates resources from contracts, so this is mostly validation + fixtures) |
| 10.6-deploy-and-verify | `bundle validate` → `bundle deploy -t dev` → drop sample into landing → run job → assert row count, schema, quarantine empty, log row written. Reports evidence |
| 10.7-promote | Adds env to contract's `environments`, PR; CI deploys on merge |
| 10.8-schema-change | Triggered by `_rescued_data` non-empty: diff, propose contract change PR |

Flow and gates:

```
intake ─▶ profile ─▶ draft contract ─▶ contract-reviewer ─▶ PR #1 (contract)  ◀── GATE 1: owner approves
                                                               │ merge
         prereqs missing? ─▶ infra-deployer ─▶ Terraform PR ───┤ (merged + applied)
                                                               ▼
                          CI: bundle deploy -t dev ─▶ 10.6 verify ─▶ report
                                                               ▼
                          10.7 promote ─▶ PR #2 ─▶ GATE 2: merge ─▶ CI deploys prod
```

Agents may deploy to dev directly during 10.6 (fast feedback). Anything above dev goes only
through merged PRs and CI.

## Repos

- `databricks` (existing): platform Terraform. Gains landing bucket, storage credential,
  external location, service principal, `sp_` groups.
- **`data-pipelines` (new sibling)**: the bundle. Added to `01-clone-sibling-repo/repos.txt` so
  Arlo clones it.

```
data-pipelines/
  databricks.yml               # targets: dev (stg, prod later)
  resources/                   # generated from contracts (python resource loader)
  src/ingest_bronze/           # generic engine notebook + format adapters
  datasets/<domain>/<source>/<dataset>.yaml
  schemas/dataset-contract.schema.json
  tests/fixtures/<dataset>/    # sample files used by CI unit tests
  .github/workflows/           # pr: lint+validate+unit tests; main: deploy dev; release: prod
```

Why a separate repo: pipeline changes are frequent and per-dataset; infra changes are rare and
risky. Different cadence, different reviewers, different CI. Mixing them means every dataset PR
triggers a Terraform plan.

## Platform prerequisites (Terraform, via new 05 skills)

| New skill | Creates |
|---|---|
| 5.5-create-landing-zone | S3 landing bucket per env (encrypted, versioned, lifecycle), IAM role with UC trust, storage credential, external location `landing_<env>` |
| 5.6-create-service-principal | Job-runner SP per domain/env; builds the reserved `sp_` group type (`sp_<env>_<domain>_writer`) |
| 5.7-create-schema | Schemas aren't modelled yet; `bronze_<source>` and `ops` per catalog |

Naming additions for `docs/naming-conventions.md`: schema `bronze_<source_system>`, table
`<dataset>`, job `ingest_<source>_<dataset>`, landing prefix `<source>/<dataset>/`.

## Phases

| Phase | Scope | Done when |
|---|---|---|
| 0. Platform prereqs | 5.5–5.7 in Terraform; `dev_<pilot_domain>` catalog; SP + groups | External location reachable from workspace; SP can write a test table |
| 1. Manual pilot | Engine notebook, contract schema, bundle skeleton, one CSV dataset hand-onboarded end to end via DAB to dev | Pilot file lands → job fires → bronze table + log row; re-drop is a no-op |
| 2. Agentify | Skills 10.0–10.6, three agents; re-onboard pilot plus a second dataset purely through the agent | Second dataset onboarded with zero hand-written code |
| 3. Breadth + ops | json/parquet/xml, then Excel + fixed-width adapters; schema-change flow (10.8); freshness SLA check + failure alerts; data-pipelines CI | Drift raises a PR automatically; late file raises an alert |
| 4. Promotion | Needs stg/prod workspaces (09-environment-setup); 10.7 + prod release workflow | Pilot runs in prod via CI only |

Phase 1 is deliberately manual: automate a path only after it's proven by hand, otherwise the
agent encodes a broken design.

## Pilot results (2026-11-16)

Engine proven end to end on a synthetic dataset in `org-bu1-us-east-1-dev`, via the sibling
`data-pipelines` repo (local only, no remote yet). Contract
`datasets/claims/payer_portal/daily_claims.yaml` → generator → bundle deploy -t dev → job.

| Test | Result |
|---|---|
| First file (500 clean rows) | 500 loaded, 0 rescued |
| Rerun, no new files | 0 loaded (checkpoint idempotency works) |
| Second file, 10 non-numeric amounts | Only new file loaded: 500 rows, 10 rescued with original value kept in `_rescued_data`, amount NULL; 2% under 5% gate, run succeeded |
| Third file, extra column `diagnosis_code` | 300 rows loaded, extra column captured per row in `_rescued_data`, table schema unchanged; 100% rescued tripped the gate, job FAILED as designed |

Also verified: per-batch rows in `ops.ingestion_log`, PII column tags (`member_ssn=direct`,
`member_id=indirect`) and table tags applied from the contract. CSV columns are matched by header
name, not position, so drift is detected rather than silently shifting values.

Deviations from target design, deliberately deferred to phase 0:
- Landing zone is a managed UC volume, not S3 + external location.
- Job runs as the deploying user, not a service principal.
- Uses the workspace default catalog (dev-mode prefixes schemas `dev_<user>_`).
- File-arrival trigger is defined but paused (dev mode); runs were triggered manually.

Known gap: the quality gate runs after the write, so failing data is already in bronze
(intentional: bronze is lossless) but downstream readers must check the run status/log.

## Phase 2 build (2026-11-16)

Built: skills 10.0-10.6, agents `dataset-onboarder` (Dex) and `contract-reviewer` (Rook), scripts
`profile_file.py`, `draft_contract.py`, `dataset_ops.py` (paths/land/verify). Approval gate moved
into code: contracts carry `lifecycle.status`; the generator only emits jobs for
`approved`/`deployed` contracts with `approved_by` + `approved_at`.

## Open questions

1. Pilot dataset: which file, which domain/source? Drives catalog name and phase 0 scope.
2. Is `org_bu1_us_east_1_dev` (workspace default catalog) reused, or do we create `dev_<domain>`
   per naming conventions? Recommend the latter.
3. Excel / fixed-width in scope early? They are the expensive formats.
4. File arrival trigger vs schedule as default. Recommend file arrival with a freshness check as
   the backstop.
5. Retention/deletion of landing files after successful ingest (move to archive prefix vs S3
   lifecycle only).
