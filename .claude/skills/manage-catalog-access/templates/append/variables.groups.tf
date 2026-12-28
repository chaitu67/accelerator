
variable "groups" {
  description = "Map of account-level Databricks groups to create, keyed by a short slug (used as the group's display name and module instance key). Values come from the committed groups.auto.tfvars -- add an entry there to provision a new group; no CI/workflow changes needed. Groups are account-level (shared across every workspace attached to this account), matching how Unity Catalog grants work. See docs/naming-conventions.md: for environment = \"prod\" entries, the map key must match acl_<env>_<domain>[_<subdomain>]_<role> (e.g. acl_prod_analytics_reader) -- dev/stg keys are unrestricted. Only the \"acl\" group type (object-level catalog/schema grants, what this skill builds) is validated today; \"sp\"/\"abac\" are reserved vocabulary for capabilities not yet implemented."
  type = map(object({
    environment               = optional(string, "dev")
    member_emails             = optional(list(string), [])
    member_service_principals = optional(list(string), [])
  }))
  default = {}

  validation {
    condition = alltrue([
      for k, v in var.groups : contains(["dev", "stg", "prod"], v.environment)
    ])
    error_message = "Each group's environment must be \"dev\", \"stg\", or \"prod\"."
  }

  validation {
    # Naming pattern only enforced for prod, and only for the "acl" group type -- "sp"/"abac"
    # are reserved vocabulary for capabilities this project doesn't implement yet. See
    # docs/naming-conventions.md.
    condition = alltrue([
      for k, v in var.groups : (
        v.environment != "prod" ||
        can(regex("^(acl|sp)_(dev|stg|prod)_[a-z][a-z0-9]*(_[a-z][a-z0-9]*)*_(reader|writer|owner)$", k))
      )
    ])
    error_message = "Group keys with environment = \"prod\" must match acl_<env>_<domain>[_<subdomain>]_<role> (e.g. acl_prod_analytics_reader) -- see docs/naming-conventions.md."
  }
}
