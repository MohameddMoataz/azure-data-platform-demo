#!/usr/bin/env bash
# Interactive setup. Run it once, by one person.
#
# It asks for the settings, then:
#   1. Creates the Terraform state storage account in the resource group:
#      Entra ID only (Shared Key off), versioning + soft delete, team gets blob data access,
#      containers "tfstate" (state) and "config" (shared settings).
#   2. Writes backend.hcl and terraform/terraform.tfvars (both git-ignored).
#   3. Uploads them to the "config" container so teammates can pull them with
#      bash bootstrap/config.sh pull <state-account>
#
# It does NOT run terraform init / plan / apply.
#
# Run from Azure Cloud Shell (Bash), WSL or Git Bash, after `az login`:
#   bash bootstrap/bootstrap.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

GUID_RE='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'

die() { echo "ERROR: $*" >&2; exit 1; }

# az on Windows (Git Bash) adds \r to output; strip it.
azv() { az "$@" | tr -d '\r'; }

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

# ask VAR "Question" "default" "regex" "hint"
ask() {
  local __var="$1" __q="$2" __def="${3:-}" __re="${4:-}" __hint="${5:-}" __ans
  while true; do
    if [[ -n "$__def" ]]; then
      read -r -p "$__q [$__def]: " __ans
      __ans="${__ans:-$__def}"
    else
      read -r -p "$__q: " __ans
    fi
    __ans="$(trim "$__ans")"
    if [[ -z "$__ans" ]]; then echo "  A value is required."; continue; fi
    if [[ -n "$__re" && ! "$__ans" =~ $__re ]]; then echo "  Invalid value. $__hint"; continue; fi
    printf -v "$__var" '%s' "$__ans"
    return
  done
}

ask_optional() {
  local __var="$1" __q="$2" __ans
  read -r -p "$__q (blank to skip): " __ans
  printf -v "$__var" '%s' "$(trim "$__ans")"
}

confirm() { local a; read -r -p "$1 [y/N]: " a; [[ "$a" =~ ^[Yy]$ ]]; }

# "upn" -> object ID; a GUID (e.g. a group's object ID) passes through.
resolve_principal() {
  local p="$1" oid
  if [[ "$p" =~ $GUID_RE ]]; then printf '%s' "$p"; return; fi
  oid="$(azv ad user show --id "$p" --query id -o tsv 2>/dev/null || true)"
  [[ "$oid" =~ $GUID_RE ]] || die "Could not find user '$p' in Entra ID."
  printf '%s' "$oid"
}

# "a, b ,c" -> HCL list ["a", "b", "c"]
hcl_list() {
  local IFS=',' item out=() quoted
  read -ra items <<< "$1"
  for item in "${items[@]}"; do
    item="$(trim "$item")"
    [[ -n "$item" ]] && out+=("\"$item\"")
  done
  quoted="$(IFS=','; echo "${out[*]:-}")"
  printf '[%s]' "${quoted//,/, }"
}

write_file() {
  local path="$1" content="$2"
  if [[ -f "$path" ]] && ! confirm "  $path exists. Overwrite?"; then
    echo "  Kept existing $path"
    return
  fi
  printf '%s\n' "$content" > "$path"
  echo "  Wrote $path"
}

# ---------------------------------------------------------------------------
command -v az >/dev/null || die "Azure CLI (az) not found."
az account show >/dev/null 2>&1 || die "Not signed in. Run 'az login' first."

ME_UPN="$(azv ad signed-in-user show --query userPrincipalName -o tsv)"
ME_MAIL="$(azv ad signed-in-user show --query mail -o tsv 2>/dev/null || true)"
[[ -n "$ME_MAIL" && "$ME_MAIL" != "None" ]] || ME_MAIL="$ME_UPN"

echo
echo "Demo platform setup. Press Enter to accept the value in [brackets]."
echo

ask SUBSCRIPTION_ID "Subscription ID" "$(azv account show --query id -o tsv)" "$GUID_RE" "Expected a GUID."
az account set --subscription "$SUBSCRIPTION_ID"
ask TENANT_ID "Tenant ID" "$(azv account show --query tenantId -o tsv)" "$GUID_RE" "Expected a GUID."

ask RESOURCE_GROUP "Resource group to deploy into" ""
az group show -n "$RESOURCE_GROUP" >/dev/null 2>&1 || die "Resource group '$RESOURCE_GROUP' not found or no access."

ask LOCATION "Azure region" "northeurope" '^[a-z0-9]+$' "Use the short name, e.g. northeurope or uaenorth."
ask PREFIX "Name prefix" "dpdemo" '^[a-z][a-z0-9]{2,11}$' "3-12 lowercase letters/numbers, starting with a letter."
ask NAME_SUFFIX "Name suffix (makes global names unique)" "" '^[a-z0-9]{2,6}$' "2-6 lowercase letters/numbers."

DEFAULT_STATE="st${PREFIX}tf${NAME_SUFFIX}"
DEFAULT_STATE="${DEFAULT_STATE:0:24}"
ask STATE_ACCOUNT "State storage account name" "$DEFAULT_STATE" '^[a-z0-9]{3,24}$' "3-24 lowercase letters/numbers."

ask TEAM_UPNS "Team UPNs, comma-separated (Fabric capacity admins, Key Vault admins, lake read/write)" "$ME_UPN"
ask_optional DEV_PRINCIPALS "Developer UPNs or group object IDs for data lake read/write, comma-separated"

ask DBW_NAME "Existing Databricks workspace name" "dbw-${PREFIX}-${NAME_SUFFIX}" '^[A-Za-z0-9_-]{3,64}$' "3-64 letters, numbers, hyphens or underscores (no + or spaces)."
ask DBW_RG "Databricks workspace resource group" "$RESOURCE_GROUP"
ask_optional CATALOG_GROUP "Databricks account group for the demo catalog"

ask FABRIC_SKU "Fabric capacity SKU (F2 to build, resize for demo day)" "F2" '^F(2|4|8|16|32|64)$' "One of F2, F4, F8, F16, F32, F64."
ask BUDGET_AMOUNT "Monthly budget amount, in the subscription's billing currency (check AED or USD in Cost Management)" "450" '^[0-9]+$' "Whole number."
ask BUDGET_EMAILS "Budget alert emails, comma-separated" "$ME_MAIL"
ask_optional PURVIEW_PRINCIPAL_ID "Purview managed identity object ID"
if [[ -n "$PURVIEW_PRINCIPAL_ID" && ! "$PURVIEW_PRINCIPAL_ID" =~ $GUID_RE ]]; then
  die "Purview managed identity object ID must be a GUID."
fi

BUDGET_START="$(date -u +%Y-%m-01T00:00:00Z)"

# --- Resolve object IDs -----------------------------------------------------------
echo
echo "Looking up object IDs..."
TEAM_BLOCK=""
TEAM_OIDS=()
IFS=',' read -ra TEAM_ARR <<< "$TEAM_UPNS"
for upn in "${TEAM_ARR[@]}"; do
  upn="$(trim "$upn")"
  [[ -z "$upn" ]] && continue
  # Team entries become Fabric capacity admins, which takes UPNs, not object IDs.
  [[ "$upn" == *@* ]] || die "Team member '$upn' must be a UPN (name@domain). Put groups under developers instead."
  oid="$(resolve_principal "$upn")"
  TEAM_OIDS+=("$oid")
  TEAM_BLOCK+="  { upn = \"$upn\", object_id = \"$oid\" },"$'\n'
  echo "  $upn -> $oid"
done
(( ${#TEAM_OIDS[@]} > 0 )) || die "At least one team member is required."

DEV_OIDS=""
if [[ -n "$DEV_PRINCIPALS" ]]; then
  IFS=',' read -ra DEV_ARR <<< "$DEV_PRINCIPALS"
  for p in "${DEV_ARR[@]}"; do
    p="$(trim "$p")"
    [[ -z "$p" ]] && continue
    oid="$(resolve_principal "$p")"
    DEV_OIDS+="${DEV_OIDS:+,}$oid"
    echo "  $p -> $oid"
  done
fi

if ! az resource show -g "$DBW_RG" -n "$DBW_NAME" --resource-type Microsoft.Databricks/workspaces >/dev/null 2>&1; then
  echo "  Note: Databricks workspace '$DBW_NAME' not found in '$DBW_RG' yet. terraform plan will fail until it exists."
fi

# --- Preflight checks (warnings only) ----------------------------------------------------
# These catch the things that otherwise fail halfway through terraform apply.
echo
echo "Preflight checks"
WARNINGS=0
warn() { echo "  WARNING: $*"; WARNINGS=$((WARNINGS + 1)); }

# 1. Terraform and this script create role assignments. Contributor can't do that.
ME_OID="$(azv ad signed-in-user show --query id -o tsv)"
RG_ID="$(azv group show -n "$RESOURCE_GROUP" --query id -o tsv)"
MY_ROLES="$(azv role assignment list --assignee "$ME_OID" --scope "$RG_ID" --include-inherited --include-groups --query "[].roleDefinitionName" -o tsv 2>/dev/null || true)"
if grep -qx "Owner" <<< "$MY_ROLES" || grep -qx "User Access Administrator" <<< "$MY_ROLES"; then
  echo "  OK   You can create role assignments on $RESOURCE_GROUP."
else
  warn "You don't appear to be Owner (or User Access Administrator) on $RESOURCE_GROUP. Roles found: ${MY_ROLES//$'\n'/, }. Role assignments in bootstrap and terraform apply will fail."
fi

# 2. The provider block turns off automatic registration, so these must already be registered.
for rp in Microsoft.Storage Microsoft.KeyVault Microsoft.DataFactory Microsoft.Fabric Microsoft.Databricks; do
  st="$(azv provider show -n "$rp" --query registrationState -o tsv 2>/dev/null || echo Unknown)"
  if [[ "$st" == "Registered" ]]; then
    echo "  OK   $rp registered."
  else
    warn "$rp is '$st'. Someone with subscription rights needs to register it."
  fi
done

# 3. vCPU quota for the shared cluster: driver + workers, all the same VM size.
#    Keep these in step with node_type and workers in terraform/variables.tf.
NODE_TYPE="Standard_D4ds_v5"
NODES=3
# Query a list of rows ([?...].[a, b]) so tsv prints "a<TAB>b" on one line.
# A single flat list ([0].[a, b]) would print one value per line instead.
SKU_ROW="$(azv vm list-skus -l "$LOCATION" --size "$NODE_TYPE" --resource-type virtualMachines \
  --query "[?name=='$NODE_TYPE'].[family, capabilities[?name=='vCPUs'].value | [0]]" -o tsv 2>/dev/null | head -n1 || true)"
FAMILY="$(cut -f1 <<< "$SKU_ROW")"
VCPUS="$(cut -s -f2 <<< "$SKU_ROW")"
if [[ -n "$FAMILY" && "$VCPUS" =~ ^[0-9]+$ ]]; then
  NEED=$((VCPUS * NODES))
  for q in "$FAMILY" cores; do
    used=""; limit=""
    read -r used limit < <(azv vm list-usage -l "$LOCATION" --query "[?name.value=='$q'].[currentValue, limit]" -o tsv 2>/dev/null | head -n1 || true) || true
    if [[ "${used:-}" =~ ^[0-9]+$ && "${limit:-}" =~ ^[0-9]+$ ]] && (( limit - used >= NEED )); then
      echo "  OK   Quota $q in $LOCATION: $used of $limit used, cluster needs $NEED."
    else
      warn "Quota $q in $LOCATION: ${used:-?} of ${limit:-?} used, cluster needs $NEED vCPU. Request more quota or use a smaller node_type."
    fi
  done
else
  warn "Could not look up $NODE_TYPE in $LOCATION. Check the VM size is available there."
fi

(( WARNINGS == 0 )) || echo "  $WARNINGS warning(s). You can carry on, but expect terraform apply to fail until they're fixed."

# --- Summary ------------------------------------------------------------------------
cat <<EOF

Summary
  Subscription        $SUBSCRIPTION_ID
  Tenant              $TENANT_ID
  Resource group      $RESOURCE_GROUP
  Region              $LOCATION
  Prefix / suffix     $PREFIX / $NAME_SUFFIX
  State account       $STATE_ACCOUNT
  Team                $TEAM_UPNS
  Developers          ${DEV_PRINCIPALS:-none}
  Databricks          $DBW_NAME (in $DBW_RG)
  Catalog group       ${CATALOG_GROUP:-none (owner and admins only)}
  Fabric SKU          $FABRIC_SKU
  Budget              $BUDGET_AMOUNT / month from $BUDGET_START -> $BUDGET_EMAILS
  Purview identity    ${PURVIEW_PRINCIPAL_ID:-not set}

EOF
confirm "Create the state storage account and write the config files?" || die "Cancelled."

# --- State storage account ------------------------------------------------------------
echo
echo "State storage account"
if az storage account show -n "$STATE_ACCOUNT" -g "$RESOURCE_GROUP" >/dev/null 2>&1; then
  echo "  $STATE_ACCOUNT already exists."
else
  az storage account create \
    --name "$STATE_ACCOUNT" \
    --resource-group "$RESOURCE_GROUP" \
    --location "$LOCATION" \
    --sku Standard_LRS \
    --kind StorageV2 \
    --min-tls-version TLS1_2 \
    --allow-blob-public-access false \
    --allow-shared-key-access false \
    --tags project=data-platform-demo purpose=terraform-state managed_by=bootstrap \
    --output none
  echo "  Created $STATE_ACCOUNT (Entra ID only)."
fi
SA_ID="$(azv storage account show -n "$STATE_ACCOUNT" -g "$RESOURCE_GROUP" --query id -o tsv)"

az storage account blob-service-properties update \
  --account-name "$STATE_ACCOUNT" \
  --resource-group "$RESOURCE_GROUP" \
  --enable-versioning true \
  --enable-delete-retention true \
  --delete-retention-days 7 \
  --enable-container-delete-retention true \
  --container-delete-retention-days 7 \
  --output none
echo "  Versioning and soft delete on."

for oid in "${TEAM_OIDS[@]}"; do
  if az role assignment create \
      --assignee-object-id "$oid" \
      --assignee-principal-type User \
      --role "Storage Blob Data Contributor" \
      --scope "$SA_ID" \
      --output none 2>/dev/null; then
    echo "  Blob data access granted to $oid"
  else
    echo "  $oid: already has access (or assignment failed, check the portal)"
  fi
done

for c in tfstate config; do
  az storage container-rm create \
    --storage-account "$STATE_ACCOUNT" \
    --resource-group "$RESOURCE_GROUP" \
    --name "$c" \
    --output none
done
echo "  Containers 'tfstate' and 'config' ready."

# --- Config files -----------------------------------------------------------------------
echo
echo "Config files"

write_file "$REPO_ROOT/backend.hcl" "# Generated by bootstrap/bootstrap.sh. Do not commit.
storage_account_name = \"$STATE_ACCOUNT\"
container_name       = \"tfstate\"
key                  = \"demo.tfstate\"
use_azuread_auth     = true
subscription_id      = \"$SUBSCRIPTION_ID\"
tenant_id            = \"$TENANT_ID\""

PURVIEW_HCL="null"
[[ -n "$PURVIEW_PRINCIPAL_ID" ]] && PURVIEW_HCL="\"$PURVIEW_PRINCIPAL_ID\""
CATALOG_HCL="null"
[[ -n "$CATALOG_GROUP" ]] && CATALOG_HCL="\"$CATALOG_GROUP\""

write_file "$REPO_ROOT/terraform/terraform.tfvars" "# Generated by bootstrap/bootstrap.sh. Do not commit; share with bootstrap/config.sh.

subscription_id     = \"$SUBSCRIPTION_ID\"
resource_group_name = \"$RESOURCE_GROUP\"
location            = \"$LOCATION\"

prefix      = \"$PREFIX\"
name_suffix = \"$NAME_SUFFIX\"

team_members = [
${TEAM_BLOCK}]

extra_storage_contributor_ids = $(hcl_list "$DEV_OIDS")
purview_principal_id          = $PURVIEW_HCL

databricks_workspace_name           = \"$DBW_NAME\"
databricks_workspace_resource_group = \"$DBW_RG\"
catalog_access_group                = $CATALOG_HCL

fabric_sku = \"$FABRIC_SKU\"

budget_amount     = $BUDGET_AMOUNT
budget_start_date = \"$BUDGET_START\"
budget_emails     = $(hcl_list "$BUDGET_EMAILS")"

# --- Share with the team ------------------------------------------------------------------
echo
echo "Uploading config to the '$STATE_ACCOUNT/config' container"
bash "$SCRIPT_DIR/config.sh" push "$STATE_ACCOUNT"

cat <<EOF

Done. Teammates get the same config with:
  bash bootstrap/config.sh pull $STATE_ACCOUNT

Next:
  cd terraform
  terraform init -backend-config=../backend.hcl
  terraform validate
  terraform plan -out tfplan
  terraform apply tfplan
EOF
