# Resource-group budget. Limits to know:
#   - Databricks cluster VMs bill in the workspace's managed resource group, which this budget can't see.
#   - Purview charges bill to the subscription linked to the tenant's Purview account.
#   - Budgets only send alerts; they never stop anything.
resource "azurerm_consumption_budget_resource_group" "demo" {
  name              = "budget-${var.prefix}"
  resource_group_id = data.azurerm_resource_group.rg.id
  amount            = var.budget_amount
  time_grain        = "Monthly"

  time_period {
    start_date = var.budget_start_date
  }

  dynamic "notification" {
    for_each = [50, 80, 100]
    content {
      enabled        = true
      threshold      = notification.value
      operator       = "GreaterThanOrEqualTo"
      threshold_type = "Actual"
      contact_emails = var.budget_emails
    }
  }
}
