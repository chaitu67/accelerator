# platform-deployment skills

The skills in this phase create **real, billed** Databricks/AWS infrastructure inside
the sibling `databricks` repo's `infrastructure/` Terraform project. This is the group that
actually runs `terraform apply` for the first time against real resources.

## Why this comes after terraform-setup and github-cicd, not right after terraform-setup

This group deliberately runs last in the setup sequence:

```
clone-sibling-repos          -> get the databricks repo
setup-local-env             -> local tooling (terraform, aws, databricks, gh)
terraform-setup             -> scaffold the Terraform project, confirm the environment
github-cicd                 -> remote S3 backend + GitHub Actions pipeline
platform-deployment  -> THIS GROUP: the first real terraform apply
```

Earlier, workspace creation lived in the `terraform-setup` group and ran right after
scaffolding — meaning the very first `terraform apply` wrote to **local** state, and only later
(via `github-cicd`) would that state get migrated into S3. That's a real workspace/IAM/S3
footprint created under local state, then moved — extra risk and an extra step for no benefit.

Renumbering this as `platform-deployment`, run *after* `github-cicd`, means:

- `backend.tf` already points at the S3 backend before this skill ever runs `terraform apply`.
- The AWS OIDC role `configure-github-oidc` created is already scoped and ready, so CI can
  manage this same infrastructure going forward without a separate credentials migration.
- State is clean, remote, and shared from the very first resource this project ever creates —
  nothing to migrate later.

## Skills in this phase

- `create-workspace` — provisions Databricks-on-AWS workspaces (Databricks-managed VPC) via
  a shared `modules/workspace` Terraform module, instantiated per-workspace from a committed
  `workspaces.auto.tfvars` map: gather details, implement (scaffold the module — a no-op after
  the first workspace), deploy (plan → review → apply, either locally or through the
  `github-cicd` pipeline). Adding workspace #2+ is a single edit to that committed file —
  never a CI workflow or GitHub repo variable change.
- `create-catalog` — creates Unity Catalog catalogs (with schemas) backed by external
  S3 storage, via a shared `modules/catalog` module instantiated per-catalog from a committed
  `catalogs.auto.tfvars` map — same standing pattern as `create-workspace`, but workspace-scoped (plain
  default `databricks` provider) rather than account-scoped, and assumes a metastore already
  exists/is assigned rather than creating one.
- `manage-catalog-access` — creates account-level Databricks groups (with members) via a
  shared `modules/group` module instantiated per-group from a committed `groups.auto.tfvars` map,
  and grants those groups privileges on catalogs/schemas (from `create-catalog`) via root-level
  `databricks_grants` resources instantiated per-grant from a committed
  `catalog_access.auto.tfvars` map. Mixes both provider scopes: groups are account-scoped (like
  `create-workspace`), grants are workspace-scoped (like `create-catalog`). Does not grant workspace login access itself
  — see its SKILL.md "Known gap."
- `create-volume` — creates Unity Catalog volumes (MANAGED or EXTERNAL) inside an existing
  catalog/schema (from `create-catalog`), via a shared `modules/volume` module instantiated per-volume from a
  committed `volumes.auto.tfvars` map. Workspace-scoped, same as `create-catalog`. EXTERNAL volumes default
  their storage location to a subpath under their own catalog's existing external location, rather
  than provisioning a new bucket/IAM role/external location per volume. Does not grant anyone
  read/write access to the volume itself — see its SKILL.md "Known gap."

## Naming conventions (catalogs and groups)

`create-catalog` and `manage-catalog-access` both enforce an enterprise naming convention for `environment = "prod"`
catalogs/groups, via real Terraform `validation` blocks on `var.catalogs`/`var.groups` in
`databricks/infrastructure/variables.tf` (not just conversational discipline) — `dev`/`stg`
entries are never restricted. The canonical definition, including the group-type vocabulary
(`acl` implemented, `sp`/`abac` reserved for capabilities not yet built) lives in
`databricks/docs/naming-conventions.md` — read it before running `create-catalog`'s Step 2 or `manage-catalog-access`'s Step 1 for
a `prod` entry.

## Before running anything in this phase

Confirm `check-prerequisites` (base Terraform environment) **and**
`check-cicd-prerequisites` (remote backend, OIDC role, CI pipeline) both pass. `create-workspace` checks
this itself and tells you which to run if either is incomplete — don't skip straight here.

## Convention

- A new skill follows [`docs/skill-standard.md`](../../skill-standard.md): its own folder
  `.claude/skills/<name>/` (flat, no numbers) with `metadata.layer: platform`. Its
  place in this phase is set by `metadata.requires`, and it shows up in `registry/skills.yaml`.

## Constraints (apply to the whole phase)

- Never runs before `github-cicd`'s prerequisites are confirmed — that ordering is the
  entire point of this group existing separately from `terraform-setup`.
- Never applies without a human-reviewed `plan` step first, whether that plan/apply happens
  locally or through the GitHub Actions pipeline.
- Never guesses account IDs, region, naming, or which AWS identity is active — always confirmed
  with the user first, since this group is where real, billed infrastructure actually gets
  created.
