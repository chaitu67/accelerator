# Workspace entitlements for service principals, one databricks_entitlements resource per
# entry in var.service_principal_entitlements (keyed by application ID; see variables.tf).
# A workspace assignment (user_service_principals / admin_service_principals) lets a principal
# into the workspace, but where the workspace's "users" group carries no default entitlements it
# still cannot call workspace APIs until it holds workspace-access. Add an entry to the committed
# entitlements.auto.tfvars, never edit this file. Workspace-scoped (plain default databricks
# provider), so it applies to the workspace that provider targets -- the same rule as
# catalog_access.tf.
data "databricks_service_principal" "entitled" {
  for_each       = var.service_principal_entitlements
  application_id = each.key
}

resource "databricks_entitlements" "service_principal" {
  for_each              = var.service_principal_entitlements
  service_principal_id  = data.databricks_service_principal.entitled[each.key].id
  workspace_access      = each.value.workspace_access
  databricks_sql_access = each.value.databricks_sql_access
}
