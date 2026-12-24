
variable "catalog_grants" {
  description = "Map of Unity Catalog privilege grants, keyed by an arbitrary slug. Each entry grants one or more groups' privileges on either a whole catalog (schema left null) or one schema within it (schema set). Values come from the committed catalog_access.auto.tfvars -- add an entry there to grant access; no CI/workflow changes needed. `catalog` must reference an existing key in var.catalogs (create-catalog); `group` in each grants[] entry must reference an existing key in var.groups."
  type = map(object({
    catalog = string
    schema  = optional(string)
    grants = list(object({
      group      = string
      privileges = list(string)
    }))
  }))
  default = {}
}
