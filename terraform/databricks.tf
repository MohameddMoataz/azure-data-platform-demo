# ---------------------------------------------------------------------------
# Managed identity that Unity Catalog uses to reach the data lake.
# ---------------------------------------------------------------------------
resource "azurerm_databricks_access_connector" "uc" {
  name                = "ac-${var.prefix}-${var.name_suffix}"
  resource_group_name = local.rg_name
  location            = var.location
  tags                = local.tags

  identity {
    type = "SystemAssigned"
  }
}

data "databricks_spark_version" "lts" {
  long_term_support = true
}

# ---------------------------------------------------------------------------
# Cost guardrail: clusters created under this policy use one VM size,
# have at most max_workers workers, stop after the idle timeout and run without Photon.
# ---------------------------------------------------------------------------
resource "databricks_cluster_policy" "demo" {
  name = "${var.prefix}-cost-guardrail"

  definition = jsonencode({
    "autotermination_minutes" = { type = "fixed", value = var.autotermination_minutes }
    "node_type_id"            = { type = "allowlist", values = [var.node_type], defaultValue = var.node_type }
    "driver_node_type_id"     = { type = "allowlist", values = [var.node_type], defaultValue = var.node_type }
    "num_workers"             = { type = "range", minValue = 0, maxValue = var.max_workers, defaultValue = var.workers }
    "autoscale.max_workers"   = { type = "range", maxValue = var.max_workers }
    "runtime_engine"          = { type = "fixed", value = "STANDARD" }
    "custom_tags.project"     = { type = "fixed", value = var.project_tag }
  })
}

# ---------------------------------------------------------------------------
# One shared cluster for the team (Unity Catalog standard access mode).
# Creating it starts it once; it then stops after the idle timeout.
# ---------------------------------------------------------------------------
resource "databricks_cluster" "shared" {
  cluster_name            = "${var.prefix}-shared"
  spark_version           = coalesce(var.spark_version, data.databricks_spark_version.lts.id)
  node_type_id            = var.node_type
  driver_node_type_id     = var.node_type
  num_workers             = var.workers
  autotermination_minutes = var.autotermination_minutes
  policy_id               = databricks_cluster_policy.demo.id
  data_security_mode      = "USER_ISOLATION"
  runtime_engine          = "STANDARD"

  custom_tags = {
    project = var.project_tag
  }
}

# ---------------------------------------------------------------------------
# Serverless SQL warehouse: smallest size, single cluster, short auto-stop.
# ---------------------------------------------------------------------------
resource "databricks_sql_endpoint" "serverless" {
  name                      = "${var.prefix}-serverless"
  cluster_size              = var.warehouse_size
  min_num_clusters          = 1
  max_num_clusters          = 1
  auto_stop_mins            = var.warehouse_auto_stop_mins
  enable_serverless_compute = true
  warehouse_type            = "PRO"

  tags {
    custom_tags {
      key   = "project"
      value = var.project_tag
    }
  }
}

# ---------------------------------------------------------------------------
# Access for everyone in the workspace ("users" group). databricks_permissions is
# authoritative per object: other non-admin permissions on these objects are reset.
# Admins keep full access.
# ---------------------------------------------------------------------------
resource "databricks_permissions" "policy" {
  cluster_policy_id = databricks_cluster_policy.demo.id

  access_control {
    group_name       = "users"
    permission_level = "CAN_USE"
  }
}

resource "databricks_permissions" "cluster" {
  cluster_id = databricks_cluster.shared.id

  access_control {
    group_name       = "users"
    permission_level = "CAN_RESTART"
  }
}

resource "databricks_permissions" "warehouse" {
  sql_endpoint_id = databricks_sql_endpoint.serverless.id

  access_control {
    group_name       = "users"
    permission_level = "CAN_USE"
  }
}
