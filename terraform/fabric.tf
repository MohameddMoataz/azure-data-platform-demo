# ---------------------------------------------------------------------------
# Fabric capacity. The Fabric workspace on it is created in the Fabric portal.
# ---------------------------------------------------------------------------
resource "azurerm_fabric_capacity" "fc" {
  count = var.enable_fabric ? 1 : 0

  name                = "fc${local.base}" # lowercase letters and numbers only
  resource_group_name = local.rg_name
  location            = var.location

  # Users go in as UPNs; service principals would go in as object IDs.
  administration_members = [for m in var.team_members : m.upn]

  sku {
    name = var.fabric_sku
    tier = "Fabric"
  }

  tags = local.tags
}
