# Workspace-scoped resources land wherever the default provider points

Applies to: `create-catalog`, `manage-catalog-access` (grants), `create-volume`, and any other
skill that uses the plain default `databricks` provider.

**What happens.** Unity Catalog resources (catalogs, schemas, storage credentials, external
locations, grants, volumes) are workspace-scoped. They use the single default `databricks`
provider in `providers.tf`, configured by `databricks_host`/`databricks_profile` locally or the
`DATABRICKS_HOST` repo variable in CI. They are created in whichever workspace that provider
currently targets, silently, even if a different workspace was intended.

**Before every run.**

1. List the workspaces in `workspaces.auto.tfvars` and ask which one is intended (confirm even
   when there is only one).
2. Check the intended workspace's real URL: `terraform output workspace_urls`, or the Account
   Console.
3. Check what the provider targets now: locally
   `databricks auth describe --profile <databricks_profile from terraform.tfvars>`; in CI the
   `DATABRICKS_HOST` repo variable.
4. If they differ, stop and ask: repoint the provider (`databricks auth login --profile <name>`,
   update `databricks_profile` in `terraform.tfvars`, `gh variable set DATABRICKS_HOST` for CI),
   or choose the workspace that already matches.

Skip re-asking only when a sibling skill confirmed the same target earlier in the same
conversation and nothing changed since.

**Known limitation.** This Terraform can target one workspace at a time for these resources,
because provider blocks cannot be generated with `for_each`. Resources in two workspaces in the
same state need a manually added aliased provider per workspace. That is a design change; say so
rather than improvising around it. (`01-pattern` units avoid this with a provider scoped inside
their own module; see `two-phase-unit-rollout.md`.)
