output "storage_account_name" {
  description = "Data lake (ADLS Gen2) account."
  value       = azurerm_storage_account.adls.name
}

output "data_factory_name" {
  value = var.enable_data_factory ? azurerm_data_factory.adf[0].name : null
}

output "key_vault_name" {
  value = azurerm_key_vault.kv.name
}

output "fabric_capacity_name" {
  description = "Assign the Fabric workspace to this capacity."
  value       = var.enable_fabric ? azurerm_fabric_capacity.fc[0].name : null
}

output "databricks_workspace_url" {
  value = "https://${data.azurerm_databricks_workspace.dbw.workspace_url}"
}

output "shared_cluster_id" {
  value = databricks_cluster.shared.id
}

output "sql_warehouse_id" {
  value = databricks_sql_endpoint.serverless.id
}

output "catalog_name" {
  value = var.enable_unity_catalog ? databricks_catalog.demo[0].name : null
}
