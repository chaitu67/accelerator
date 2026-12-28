variable "service_principal_entitlements" {
  description = "Map of workspace entitlements for service principals, keyed by application ID (a client ID, not a secret). Values come from the committed entitlements.auto.tfvars. workspace_access (default true) lets the principal use workspace APIs such as bundle deploys; databricks_sql_access (default false) is opt-in. Applies to the workspace the default databricks provider targets."
  type = map(object({
    workspace_access      = optional(bool, true)
    databricks_sql_access = optional(bool, false)
  }))
  default = {}
}
