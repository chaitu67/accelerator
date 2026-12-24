
output "group_names" {
  description = "Map of group slug -> group display name, for every entry in var.groups."
  value       = { for k, m in module.group : k => m.group_name }
}
