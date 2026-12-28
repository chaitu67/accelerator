---
name: setup-landing-zone
description: Sets up a domain's landing zone for standard datasets: the <env>_<domain> catalog with landing and standard schemas plus the landing.files volume where source files arrive, in two PRs. Use when the user wants files to land somewhere for a new domain, or before onboarding the first standard dataset of a domain. Not for one-off catalogs or volumes (use create-catalog or create-volume).
metadata:
  layer: data
  kind: workflow
  risk: writes-infra
  requires: [create-catalog, create-volume, open-terraform-pr]
---

# Set up landing zone

## Goal

The domain has the catalog `<env>_<domain>` with schemas `landing` and `standard`, a landing
external location at `s3://<catalog bucket>/landing`, and the EXTERNAL volume `landing.files`
over it. Files can then land at `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/`, as
[`docs/dataset-standard.md`](../../../docs/dataset-standard.md) defines. It writes tfvars entries
and opens PRs; it never applies.

## When to use

### Use when

- The user wants a landing place for a domain's source files.
- A standard dataset is being onboarded and its domain has no landing zone yet.

### Do not use when

- The user wants a catalog or volume for another purpose — use `create-catalog` or `create-volume`.
- The landing zone exists and the user wants a dataset's contract — use `draft-data-contract`.

## Inputs

### From the user

- **Environment** — `dev`, `stg` or `prod`. Default `dev`.
- **Domain** — lower snake case, e.g. `sales`. No default; ask.
- **Bucket name** — default `<env>-<domain>-uc-storage-<8 random hex>`. It must contain
  `uc-storage`, because the CI role may only create buckets named that way.

### From the repo

- `<infra-repo>/infrastructure/catalogs.auto.tfvars` and `volumes.auto.tfvars` — read and appended to.
- `docs/naming-conventions.md` — the standard-dataset names.

### From upstream skills

- `create-catalog` and `create-volume` — their modules must be scaffolded (with the catalog module's
  `landing` input).
- `open-terraform-pr` — submits each change.

## Prerequisites

- [ ] `check-cicd-prerequisites` passes and `DATABRICKS_HOST` points at the target workspace.
- [ ] The CI service principal is admin of that workspace (`admin_service_principals`), so it can
      create catalogs, storage credentials and external locations.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Check what exists
- [ ] Step 2: Add the catalog and open its PR
- [ ] Step 3: Add the landing volume and open its PR
- [ ] Step 4: Validate
```

### Step 1: Check what exists

Run `${CLAUDE_SKILL_DIR}/setup.sh status <env> <domain>` and tell the user what is missing.

### Step 2: Add the catalog and open its PR

Run `${CLAUDE_SKILL_DIR}/setup.sh catalog <env> <domain> [--bucket <name>]`. If the catalog
already exists without `landing = true` or the two schemas, the script prints what to add.
Make that edit only after the user agrees.

Then submit it with `open-terraform-pr`. The plan must show only creates: the bucket and its
settings, the IAM role and policy, the storage credential, two external locations, the catalog
and two schemas. Report any destroy or replace on its own line and stop.

### Step 3: Add the landing volume and open its PR

After the catalog PR is applied, run `${CLAUDE_SKILL_DIR}/setup.sh volume <env> <domain>`, then
submit it with `open-terraform-pr`. The plan must create exactly one volume.

### Step 4: Validate

Run the checks under Verification.

## Outputs

### Files changed

- `<infra-repo>/infrastructure/catalogs.auto.tfvars` — one catalog entry (committed).
- `<infra-repo>/infrastructure/volumes.auto.tfvars` — one volume entry (committed).

### Report to the user

- Both PR links and their plan summaries, with any destroy on its own line.
- The landing path to drop files into: `s3://<bucket>/landing/<source>/<dataset>/`, which is the
  same folder as `/Volumes/<env>_<domain>/landing/files/<source>/<dataset>/`.

## Verification

- `databricks catalogs get <env>_<domain>` shows the catalog; `databricks schemas list <env>_<domain>`
  lists `landing` and `standard`.
- `databricks volumes read <env>_<domain>.landing.files` shows `EXTERNAL` at `s3://<bucket>/landing`.
- A test file copied to `s3://<bucket>/landing/_smoke/test.txt` is listed by
  `databricks fs ls dbfs:/Volumes/<env>_<domain>/landing/files/_smoke/`; then delete it.

## Rules

### Always

- One resource type per PR: the catalog first, the volume after it is applied.
- Terraform reaches infrastructure only through a PR and CI; show the plan and wait for approval.
- Take the environment and domain from the user; never guess the target workspace.
- Follow `docs/naming-conventions.md` (standard datasets section).

### Never

- Never edit an existing catalog or volume entry without the user agreeing to the exact change.
- Never place the landing location inside the catalog's managed root `s3://<bucket>/<catalog>`.
- Never run `terraform apply` or `destroy` locally.

## Known issues

- None.

## References

- `${CLAUDE_SKILL_DIR}/setup.sh` — execute: `status`, `catalog`, `volume`.
- `docs/dataset-standard.md` — read: landing layout and names.
