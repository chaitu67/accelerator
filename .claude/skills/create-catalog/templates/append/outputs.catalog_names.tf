
output "catalog_names" {
  description = "Map of catalog slug -> catalog name, for every entry in var.catalogs."
  value       = { for k, m in module.catalog : k => m.catalog_name }
}

output "catalog_external_location_urls" {
  description = "Map of catalog slug -> external location S3 URL, for every entry in var.catalogs."
  value       = { for k, m in module.catalog : k => m.external_location_url }
}

output "catalog_schema_full_names" {
  description = "Map of catalog slug -> list of catalog.schema full names, for every entry in var.catalogs."
  value       = { for k, m in module.catalog : k => m.schema_full_names }
}
