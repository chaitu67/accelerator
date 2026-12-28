variable "name" {
  description = "Account-level Databricks group display name."
  type        = string
}

variable "member_emails" {
  description = "Email addresses of existing Databricks account users to add as members of this group. Users must already exist in this Databricks account -- this module only looks them up (via the databricks_user data source), never provisions them."
  type        = list(string)
  default     = []
}

variable "member_service_principals" {
  description = "Application IDs (client IDs, not secrets) of existing account service principals to add as members, e.g. a deploying CI identity that needs the group's data access. Looked up, never provisioned."
  type        = list(string)
  default     = []
}
