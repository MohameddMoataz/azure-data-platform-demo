# ---------------------------------------------------------------------------
# Scope
# ---------------------------------------------------------------------------
variable "subscription_id" {
  description = "Subscription that holds the resource group."
  type        = string
}

variable "resource_group_name" {
  description = "Existing resource group. Everything is created here."
  type        = string
}

variable "location" {
  description = <<-EOT
    Azure region for every resource. Microsoft Purview data quality only works when the
    data and the Purview account are in the same region, so match the Purview account's
    region if the demo uses Purview data quality.
  EOT
  type        = string
}

# ---------------------------------------------------------------------------
# Naming and tags
# ---------------------------------------------------------------------------
variable "prefix" {
  description = "Short lowercase name used in every resource name."
  type        = string
  default     = "dpdemo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{2,11}$", var.prefix))
    error_message = "prefix: 3-12 lowercase letters/numbers, starting with a letter."
  }
}

variable "name_suffix" {
  description = "Short suffix that makes globally unique names (storage, Key Vault, Data Factory) unique, e.g. \"x01\"."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{2,6}$", var.name_suffix))
    error_message = "name_suffix: 2-6 lowercase letters/numbers."
  }
}

variable "project_tag" {
  description = "Value of the 'project' tag on every resource (also used on Databricks compute)."
  type        = string
  default     = "data-platform-demo"
}

variable "tags" {
  description = "Extra tags merged into the defaults."
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# People
# ---------------------------------------------------------------------------
variable "team_members" {
  description = <<-EOT
    The platform team. upn is used for Fabric capacity admins (must be members of this tenant,
    not guests); object_id is used for Azure role assignments.
  EOT
  type = list(object({
    upn       = string
    object_id = string
  }))

  validation {
    condition     = length(var.team_members) > 0
    error_message = "team_members needs at least one entry."
  }
}

variable "extra_storage_contributor_ids" {
  description = "Optional object IDs (developers, or a developer group) that also get read/write on the data lake."
  type        = list(string)
  default     = []
}

variable "purview_principal_id" {
  description = "Object ID of the Purview account's managed identity. Null skips the role assignment."
  type        = string
  default     = null
}

# ---------------------------------------------------------------------------
# Data lake
# ---------------------------------------------------------------------------
variable "adls_containers" {
  description = "Containers in the data lake. 'unity' holds the Unity Catalog catalog storage."
  type        = list(string)
  default     = ["landing", "bronze", "silver", "gold", "unity"]
}

# ---------------------------------------------------------------------------
# Databricks (existing workspace)
# ---------------------------------------------------------------------------
variable "databricks_workspace_name" {
  description = "Name of the existing Databricks workspace."
  type        = string
}

variable "databricks_workspace_resource_group" {
  description = "Resource group of the workspace, if different from resource_group_name."
  type        = string
  default     = null
}

variable "spark_version" {
  description = <<-EOT
    Databricks runtime for the shared cluster, e.g. "16.4.x-scala2.12". Null uses the latest LTS
    at plan time. Pin it once we've rehearsed, so a new LTS release can't change the runtime
    between the dry run and the demo.
  EOT
  type        = string
  default     = null
}

variable "node_type" {
  description = "VM size for the shared cluster (driver and workers)."
  type        = string
  default     = "Standard_D4ds_v5"
}

variable "workers" {
  description = "Workers on the shared cluster. Total nodes = workers + 1 driver."
  type        = number
  default     = 2
}

variable "max_workers" {
  description = "Largest number of workers the cluster policy allows."
  type        = number
  default     = 2
}

variable "autotermination_minutes" {
  description = "Idle minutes before clusters stop. Fixed by the cluster policy."
  type        = number
  default     = 30

  validation {
    condition     = var.autotermination_minutes >= 10 && var.autotermination_minutes <= 10000
    error_message = "autotermination_minutes must be between 10 and 10000."
  }
}

variable "warehouse_auto_stop_mins" {
  description = "Idle minutes before the serverless SQL warehouse stops."
  type        = number
  default     = 10

  validation {
    condition     = var.warehouse_auto_stop_mins >= 1
    error_message = "warehouse_auto_stop_mins must be at least 1 (0 would disable auto-stop)."
  }
}

variable "warehouse_size" {
  description = "Serverless SQL warehouse size. 2X-Small is enough for demo queries and dashboards."
  type        = string
  default     = "2X-Small"

  validation {
    condition     = contains(["2X-Small", "X-Small", "Small", "Medium"], var.warehouse_size)
    error_message = "warehouse_size must be one of 2X-Small, X-Small, Small, Medium."
  }
}

variable "enable_unity_catalog" {
  description = "Create the storage credential, external locations and demo catalog. Needs a Unity Catalog-enabled workspace."
  type        = bool
  default     = true
}

variable "catalog_name" {
  description = "Name of the demo catalog."
  type        = string
  default     = "demo"
}

variable "catalog_access_group" {
  description = "Account-level Databricks group that gets use/read/write on the demo catalog. Null = owner and admins only."
  type        = string
  default     = null
}

# ---------------------------------------------------------------------------
# Optional services
# ---------------------------------------------------------------------------
variable "enable_data_factory" {
  description = <<-EOT
    Create Azure Data Factory. Fabric pipelines and Databricks jobs can already orchestrate,
    so leave this on only if the demo needs ADF itself. Turning it off later deletes the factory.
  EOT
  type        = bool
  default     = true
}

variable "enable_fabric" {
  description = <<-EOT
    Create the Fabric capacity. Turning it off later deletes the capacity, which soft-deletes
    every Fabric item assigned to it. To stop paying while idle, pause it instead (scripts/fabric.sh).
  EOT
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------
# Fabric
# ---------------------------------------------------------------------------
variable "fabric_sku" {
  description = <<-EOT
    Fabric capacity size. F2 is plenty while we build and costs half of F4. Resizing is
    done in place (no data loss), so move up to F4 or F8 for demo day if it feels slow.
  EOT
  type        = string
  default     = "F2"

  validation {
    condition     = contains(["F2", "F4", "F8", "F16", "F32", "F64"], var.fabric_sku)
    error_message = "fabric_sku must be one of F2, F4, F8, F16, F32, F64."
  }
}

# ---------------------------------------------------------------------------
# Budget
# ---------------------------------------------------------------------------
variable "budget_amount" {
  description = <<-EOT
    Monthly budget for the resource group, in the subscription's billing currency.
    Check the currency in Cost Management first. 450 AED is about 122 USD, and the
    alerts would fire almost straight away.
  EOT
  type        = number
  default     = 450
}

variable "budget_start_date" {
  description = "First day of a month, e.g. 2026-12-01T00:00:00Z. Azure requires the 1st."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{4}-[0-9]{2}-01T00:00:00Z$", var.budget_start_date))
    error_message = "budget_start_date must be the 1st of a month in the form YYYY-MM-01T00:00:00Z."
  }
}

variable "budget_emails" {
  description = "Who gets the budget alerts (50/80/100% actual, 100% forecast). Owners of the resource group get them too."
  type        = list(string)

  validation {
    condition     = length(var.budget_emails) > 0
    error_message = "budget_emails needs at least one address."
  }
}
