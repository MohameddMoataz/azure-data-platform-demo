# ADF and the Fabric capacity became optional (count). These blocks stop Terraform
# from destroying and recreating them in an environment that was already applied.
moved {
  from = azurerm_data_factory.adf
  to   = azurerm_data_factory.adf[0]
}

moved {
  from = azurerm_fabric_capacity.fc
  to   = azurerm_fabric_capacity.fc[0]
}

moved {
  from = azurerm_role_assignment.adf_adls
  to   = azurerm_role_assignment.adf_adls[0]
}

moved {
  from = azurerm_role_assignment.adf_kv
  to   = azurerm_role_assignment.adf_kv[0]
}
