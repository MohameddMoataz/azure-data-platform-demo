# Resource-group budget. Limits to know:
#   - Databricks cluster VMs bill in the workspace's managed resource group, which this budget can't see.
#   - Purview charges bill to the subscription linked to the tenant's Purview account.
#   - Budgets only send alerts. They never stop anything.
#   - The amount is in the subscription's billing currency (AED or USD, check Cost Management).
resource "azurerm_consumption_budget_resource_group" "demo" {
  name              = "budget-${var.prefix}"
  resource_group_id = data.azurerm_resource_group.rg.id
  amount            = var.budget_amount
  time_grain        = "Monthly"

  time_period {
    start_date = var.budget_start_date
  }

  # Actual spend alerts at 50, 80 and 100 percent.
  dynamic "notification" {
    for_each = [50, 80, 100]
    content {
      enabled        = true
      threshold      = notification.value
      operator       = "GreaterThanOrEqualTo"
      threshold_type = "Actual"
      contact_emails = var.budget_emails
      contact_roles  = ["Owner"]
    }
  }

  # Early warning: fires as soon as Azure forecasts the month will go over budget,
  # which for an always-on Fabric capacity is usually within the first few days.
  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThanOrEqualTo"
    threshold_type = "Forecasted"
    contact_emails = var.budget_emails
    contact_roles  = ["Owner"]
  }

  lifecycle {
    # The start date only matters when the budget is created. Without this, re-running
    # bootstrap in a later month would try to move it.
    ignore_changes = [time_period]
  }
}
