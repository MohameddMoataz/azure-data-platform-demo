# Unity Catalog objects over the data lake.
# Workspaces enabled for Unity Catalog automatically let workspace admins create these.

locals {
  uc_containers = var.enable_unity_catalog ? toset(var.adls_containers) : toset([])
}

# Role assignments take a while to apply; external locations validate access on create.
resource "time_sleep" "uc_rbac_propagation" {
  count           = var.enable_unity_catalog ? 1 : 0
  create_duration = "90s"

  depends_on = [azurerm_role_assignment.uc_connector_adls]
}

resource "databricks_storage_credential" "adls" {
  count = var.enable_unity_catalog ? 1 : 0

  name    = "${var.prefix}-adls-mi"
  comment = "Access connector managed identity. Managed by Terraform."

  azure_managed_identity {
    access_connector_id = azurerm_databricks_access_connector.uc.id
  }

  depends_on = [time_sleep.uc_rbac_propagation]
}

resource "databricks_external_location" "lake" {
  for_each = local.uc_containers

  name            = "${var.prefix}-${each.value}"
  url             = format("abfss://%s@%s.dfs.core.windows.net/", each.value, azurerm_storage_account.adls.name)
  credential_name = databricks_storage_credential.adls[0].id
  comment         = "Managed by Terraform."

  depends_on = [azurerm_storage_container.lake]
}

resource "databricks_catalog" "demo" {
  count = var.enable_unity_catalog ? 1 : 0

  name          = var.catalog_name
  storage_root  = format("abfss://unity@%s.dfs.core.windows.net/%s", azurerm_storage_account.adls.name, var.catalog_name)
  comment       = "Demo catalog. Managed by Terraform."
  force_destroy = true # teardown removes it with its schemas and tables

  depends_on = [databricks_external_location.lake]

  lifecycle {
    precondition {
      condition     = contains(var.adls_containers, "unity")
      error_message = "adls_containers must include \"unity\": the catalog's storage lives there."
    }
  }
}

# databricks_grant manages this one group's grants only; other principals' grants are left alone.
resource "databricks_grant" "catalog" {
  count = var.enable_unity_catalog && var.catalog_access_group != null ? 1 : 0

  catalog    = databricks_catalog.demo[0].name
  principal  = var.catalog_access_group
  privileges = ["USE_CATALOG", "USE_SCHEMA", "SELECT", "MODIFY", "CREATE_SCHEMA", "CREATE_TABLE"]
}
