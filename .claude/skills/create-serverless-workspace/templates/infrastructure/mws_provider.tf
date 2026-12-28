# Account-level Databricks provider, used only by resources that operate on
# the Databricks *account* (accounts.cloud.databricks.com) rather than a
# single workspace -- e.g. creating a new workspace itself. Distinct from
# the default `databricks` provider in providers.tf, which talks to one
# already-existing workspace.
#
# Local use: an ACCOUNT ADMIN logs in through the accelerator's manage-auth skill, which reads
# DATABRICKS_ACCOUNT_ID / DATABRICKS_ACCOUNT_PROFILE from accelerator/.env and runs the browser
# OAuth login (`databricks auth login --account-id ...`). The accelerator's deploy scripts then
# pass that profile as -var databricks_account_profile=...; nothing goes in a tfvars file.
#
# CI use (GitHub Actions, via configure-github-oidc): same
# databricks_auth_type/databricks_client_id vars as the default provider in
# providers.tf -- profile is left null under github-oidc so it doesn't try to
# load a local CLI profile that does not exist on a CI runner.
# The federation policy trusting this service principal must include a
# subject covering whatever triggers this (pull_request / environment:<name>)
# for account-level calls to succeed, same as workspace-level ones.
provider "databricks" {
  alias      = "mws"
  auth_type  = var.databricks_auth_type
  host       = "https://accounts.cloud.databricks.com"
  account_id = var.databricks_account_id
  client_id  = var.databricks_client_id
  profile    = var.databricks_auth_type == null ? var.databricks_account_profile : null
}

variable "databricks_account_id" {
  description = "Databricks account ID (Account Console > top right). Required to create a workspace. Lives in the committed account.auto.tfvars; must match DATABRICKS_ACCOUNT_ID in the accelerator's .env."
  type        = string
}

variable "databricks_account_profile" {
  description = "Databricks CLI profile for account-level auth (local runs only; null under github-oidc). Set by the accelerator's deploy scripts from DATABRICKS_ACCOUNT_PROFILE in accelerator/.env via -var; do not set it in a tfvars file."
  type        = string
  default     = "ACCOUNT"
}
