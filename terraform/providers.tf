provider "azurerm" {
  subscription_id = var.subscription_id

  # Access is Owner on one resource group, so the provider must not try to
  # register resource providers (that needs subscription-level rights).
  resource_provider_registrations = "none"

  # Storage accounts have Shared Key disabled, so data-plane calls use Entra ID.
  storage_use_azuread = true

  features {
    key_vault {
      # Purging a deleted vault needs subscription-level rights.
      # The vault stays soft-deleted for soft_delete_retention_days instead (no cost).
      purge_soft_delete_on_destroy = false
    }
  }
}

data "azurerm_client_config" "current" {}

data "azurerm_resource_group" "rg" {
  name = var.resource_group_name
}

# The Databricks workspace already exists; Terraform reads it and configures what's inside.
data "azurerm_databricks_workspace" "dbw" {
  name                = var.databricks_workspace_name
  resource_group_name = coalesce(var.databricks_workspace_resource_group, var.resource_group_name)
}

# Warn (not fail) at plan time if the existing workspace doesn't match what this code needs.
check "databricks_workspace" {
  assert {
    condition     = contains(["premium", "trial"], lower(data.azurerm_databricks_workspace.dbw.sku))
    error_message = "The Databricks workspace is not Premium (or a Premium trial). Unity Catalog, cluster policies and the serverless SQL warehouse need Premium."
  }

  assert {
    condition     = replace(lower(data.azurerm_databricks_workspace.dbw.location), " ", "") == replace(lower(var.location), " ", "")
    error_message = "The Databricks workspace is in a different region from the data lake. It works, but every query pays cross-region latency and egress."
  }
}

# Authenticates with your Azure CLI login. You must be an admin of the workspace.
provider "databricks" {
  host                        = "https://${data.azurerm_databricks_workspace.dbw.workspace_url}"
  azure_workspace_resource_id = data.azurerm_databricks_workspace.dbw.id
}
