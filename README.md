# Azure data platform demo – infrastructure

Terraform for a short-lived demo data platform on Azure. It deploys a data lake, Data Factory, Key Vault and a Microsoft Fabric capacity into an existing resource group, and configures an existing Azure Databricks workspace with Unity Catalog and cost-capped compute.

## What gets deployed

| Resource | Purpose | Notes |
|---|---|---|
| ADLS Gen2 storage account | Data lake (`landing`, `bronze`, `silver`, `gold`, `unity`) | Entra ID only (Shared Key off), TLS 1.2, no public blob access |
| Azure Data Factory | Ingestion and orchestration | System-assigned managed identity |
| Key Vault | Secrets for pipelines | RBAC mode, 7-day soft delete |
| Fabric capacity | Fabric / Power BI workloads | Team members are capacity admins |
| Databricks access connector | Identity Unity Catalog uses for the lake | Managed identity |
| Databricks cluster policy | Caps VM size, workers, idle time; no Photon | Applies to every cluster created with it |
| Databricks shared cluster | Team notebooks and jobs | Standard access mode, stops after 30 idle minutes |
| Databricks serverless SQL warehouse | SQL and BI queries | 2X-Small, stops after 10 idle minutes |
| Unity Catalog credential, external locations, catalog | Governed access to the lake | Optional grant to one account-level group |
| Role assignments | Least-privilege access to the lake and Key Vault | Purview gets read-only |
| Budget | Alerts at 50 / 80 / 100 % | Resource group scope |

## Repository layout

```
bootstrap/
  bootstrap.sh   interactive setup: state storage account + generated config
  config.sh      share the config with the team (push / pull)
terraform/       single Terraform root module
backend.hcl.example
```

## How it works

- **One Terraform root, one state file.** The Databricks workspace already exists, so Terraform reads it and configures what's inside in the same run.
- **Remote state in Azure Storage.** Authenticated with Entra ID (no storage keys), locked during every run, with versioning and soft delete for recovery.
- **No environment details in git.** `bootstrap.sh` generates `backend.hcl` and `terraform/terraform.tfvars` (subscription, tenant, UPNs). Both are git-ignored and shared through a private container in the state storage account.
- **Scope.** Deploys into an existing resource group where you are Owner, and configures an existing Databricks workspace where you are admin.

## Getting started

### 1. Tools

Azure Cloud Shell (Bash) already has `az`, `terraform` and `git`. Locally you need the Azure CLI, Terraform 1.9 or later, and Bash (WSL or Git Bash).

```bash
az login
```

### 2. Setup (once, one person)

```bash
bash bootstrap/bootstrap.sh
```

It asks for the subscription, resource group, region, names, team, developers, Databricks workspace, Fabric SKU and budget. It looks up object IDs, creates the state storage account, writes the two config files and uploads them for the team.

### 3. Teammates

```bash
bash bootstrap/config.sh pull <state-storage-account>
```

### 4. Deploy

```bash
cd terraform
terraform init -backend-config=../backend.hcl
terraform validate
terraform plan -out tfplan
terraform apply tfplan
```

Commit `terraform/.terraform.lock.hcl` after the first `init`. Creating the shared cluster starts it once; it then stops on its own.

### 5. Manual steps

- **Fabric workspace:** create it in the Fabric portal, assign it to the capacity in the `fabric_capacity_name` output, and give developers Contributor or Member.
- **Microsoft Purview:** set `purview_principal_id` in `terraform/terraform.tfvars`, push the config and re-apply (Purview gets read access to the lake). Then register sources, scans and data quality rules in the Purview portal. Data quality needs the data and the Purview account in the same region.

## Changing settings

```bash
# edit terraform/terraform.tfvars, then:
bash bootstrap/config.sh push
cd terraform && terraform plan -out tfplan && terraform apply tfplan
```

## Working as a team

Everyone can run `plan`. The state can't be corrupted by two runs at once, but it can be overwritten by stale code or settings:

1. **`git pull` and `bash bootstrap/config.sh pull <account>` before every plan.** Apply only code that is on `main`.
2. **Always `plan -out tfplan`, then `apply tfplan`.** If someone changed the state after your plan, Terraform rejects the saved plan ("Saved plan is stale"). Re-plan and review.
3. **One apply at a time.** Announce it to the team. A second apply fails on the state lock instead of corrupting anything.
4. **Never use `-lock=false`.** Use `terraform force-unlock` only for your own run that crashed.
5. **Same versions.** Commit `.terraform.lock.hcl` and use the same Terraform version (Cloud Shell keeps everyone on one).
6. **If the state is damaged,** restore the previous version of the state blob in the portal (versioning is on).

Protect `main` in GitHub (pull request required) so changes are reviewed before anyone applies them.

## Security

**In place**

- Storage accounts accept Entra ID only. Shared Key is disabled, so the account keys Terraform records in state can't be used.
- Data Factory, Unity Catalog and Purview use managed identities. No secrets in code, config or pipelines.
- Key Vault uses Azure RBAC. Least-privilege roles: Purview is read-only; services get only the access they use.
- State access is limited to the team, through Entra ID and blob data roles.
- Environment details (IDs, UPNs) stay out of the repository.
- The catalog grant goes to one named group (and manages only that group's grants), not to all account users.

**Demo trade-offs (not production settings)**

- Public endpoints, no private networking. Use synthetic or masked data only.
- Terraform runs under personal accounts. Production would run it from a pipeline with a workload identity.
- Key Vault purge protection is off so teardown is clean.
- Developers get read/write on the whole lake.

## Cost controls

| Control | Where |
|---|---|
| Cluster policy: one VM size, max 2 workers, 30-minute auto-termination, no Photon | `terraform/databricks.tf` |
| SQL warehouse: 2X-Small serverless, 10-minute auto-stop | `terraform/databricks.tf` |
| Budget alerts at 50 / 80 / 100 % | `terraform/budget.tf` |

Budgets only alert; they don't stop anything. Databricks cluster VMs bill in the workspace's managed resource group, which a resource-group budget can't see. Pause the Fabric capacity in the Azure portal when it's not in use.

## Teardown

```bash
cd terraform && terraform destroy
```

Then:

1. Delete the Fabric workspace (deleting the capacity soft-deletes its items but leaves the workspace).
2. Delete the Databricks workspace if it was created only for this demo.
3. Delete the state storage account last.

Key Vault stays soft-deleted for 7 days (no cost); purging it needs subscription-level rights.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| 403 from storage right after setup or a new role assignment | Role assignments take a few minutes to apply. Wait and retry. |
| `Saved plan is stale` | Someone applied after your plan. Run `plan -out tfplan` again. |
| `Error acquiring the state lock` | Someone else is running. Wait. If it's your own crashed run, `terraform force-unlock <ID>`. |
| Databricks errors such as 401/403 | You aren't an admin of the workspace yet. |
| Unity Catalog errors on the storage credential or catalog | The workspace isn't enabled for Unity Catalog. Set `enable_unity_catalog = false` or attach it to a metastore. |
| `data.azurerm_databricks_workspace` not found | The workspace name or resource group in `terraform.tfvars` is wrong, or the workspace doesn't exist yet. |
| Budget error about the start date | `budget_start_date` must be the 1st of the current month. Update it in `terraform.tfvars` and push the config. |
