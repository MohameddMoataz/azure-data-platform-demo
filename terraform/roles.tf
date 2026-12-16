# Every assignment is scoped to a resource inside the resource group,
# which Owner on the resource group allows.

locals {
  team_by_upn = { for m in var.team_members : m.upn => m.object_id }
}

# --- Data lake -----------------------------------------------------------------

resource "azurerm_role_assignment" "team_adls" {
  for_each             = local.team_by_upn
  scope                = azurerm_storage_account.adls.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = each.value
}

resource "azurerm_role_assignment" "extra_adls" {
  for_each             = toset(var.extra_storage_contributor_ids)
  scope                = azurerm_storage_account.adls.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = each.value
}

resource "azurerm_role_assignment" "adf_adls" {
  count                = var.enable_data_factory ? 1 : 0
  scope                = azurerm_storage_account.adls.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_data_factory.adf[0].identity[0].principal_id
}

resource "azurerm_role_assignment" "uc_connector_adls" {
  scope                = azurerm_storage_account.adls.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_databricks_access_connector.uc.identity[0].principal_id
}

# Purview scans and data quality authenticate with its managed identity: read-only.
resource "azurerm_role_assignment" "purview_adls" {
  count                = var.purview_principal_id == null ? 0 : 1
  scope                = azurerm_storage_account.adls.id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = var.purview_principal_id
}

# --- Key Vault -----------------------------------------------------------------

resource "azurerm_role_assignment" "team_kv" {
  for_each             = local.team_by_upn
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Administrator"
  principal_id         = each.value
}

resource "azurerm_role_assignment" "adf_kv" {
  count                = var.enable_data_factory ? 1 : 0
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_data_factory.adf[0].identity[0].principal_id
}
