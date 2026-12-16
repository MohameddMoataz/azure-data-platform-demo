locals {
  rg_name = data.azurerm_resource_group.rg.name
  base    = "${var.prefix}${var.name_suffix}" # e.g. dpdemox01

  tags = merge({
    project    = var.project_tag
    managed_by = "terraform"
  }, var.tags)
}

# ---------------------------------------------------------------------------
# Data lake (ADLS Gen2). Entra ID only: Shared Key (account keys) is disabled,
# so the keys Terraform records in state can't be used.
# ---------------------------------------------------------------------------
resource "azurerm_storage_account" "adls" {
  name                            = "st${local.base}"
  resource_group_name             = local.rg_name
  location                        = var.location
  account_kind                    = "StorageV2"
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  access_tier                     = "Hot"
  is_hns_enabled                  = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true
  tags                            = local.tags
}

resource "azurerm_storage_container" "lake" {
  for_each           = toset(var.adls_containers)
  name               = each.value
  storage_account_id = azurerm_storage_account.adls.id
}

# ---------------------------------------------------------------------------
# Data Factory (uses its managed identity for the lake and Key Vault)
# ---------------------------------------------------------------------------
resource "azurerm_data_factory" "adf" {
  count = var.enable_data_factory ? 1 : 0

  name                = "adf-${var.prefix}-${var.name_suffix}"
  resource_group_name = local.rg_name
  location            = var.location
  tags                = local.tags

  identity {
    type = "SystemAssigned"
  }
}

# ---------------------------------------------------------------------------
# Key Vault (RBAC mode) for any secrets pipelines need
# ---------------------------------------------------------------------------
resource "azurerm_key_vault" "kv" {
  name                       = "kv-${var.prefix}-${var.name_suffix}"
  resource_group_name        = local.rg_name
  location                   = var.location
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  purge_protection_enabled   = false # demo: lets teardown remove it cleanly
  soft_delete_retention_days = 7
  tags                       = local.tags
}
