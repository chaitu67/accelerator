
variable "serverless_workspaces" {
  description = "Map of serverless-only Databricks-on-AWS workspaces to create, keyed by a short slug (the module instance key). compute_mode = SERVERLESS -- Databricks runs all compute in its own compute plane and manages default storage itself, so no cross-account IAM role, root S3 bucket, or VPC gets created in this AWS account (unlike var.workspaces' classic, Databricks-managed-VPC workspaces -- see modules/serverless_workspace vs modules/workspace). Values come from the committed serverless_workspaces.auto.tfvars -- add an entry there to provision a new serverless workspace; no CI/workflow changes needed."
  type = map(object({
    workspace_name           = string
    aws_region               = optional(string)
    pricing_tier             = optional(string, "PREMIUM")
    admin_emails             = optional(list(string), [])
    admin_service_principals = optional(list(string), [])
    user_service_principals  = optional(list(string), [])
  }))
  default = {}
}
