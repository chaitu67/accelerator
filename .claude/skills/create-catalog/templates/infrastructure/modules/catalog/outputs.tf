output "catalog_name" {
  value = databricks_catalog.this.name
  # Anything placed in this catalog by name (e.g. an EXTERNAL landing volume) waits for the
  # landing location too.
  depends_on = [databricks_external_location.landing]
}

output "external_location_url" {
  value = databricks_external_location.this.url
}

output "schema_full_names" {
  value = [for s in databricks_schema.this : "${var.name}.${s.name}"]
}

output "landing_url" {
  value = try(databricks_external_location.landing[0].url, null)
}
