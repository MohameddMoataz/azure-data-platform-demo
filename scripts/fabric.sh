#!/usr/bin/env bash
# Pause or resume the Fabric capacity. A running capacity bills every hour whether
# anyone uses it or not, so pause it at the end of each working day and over weekends.
#
#   bash scripts/fabric.sh status
#   bash scripts/fabric.sh pause
#   bash scripts/fabric.sh resume
#
# Reads the resource group from terraform/terraform.tfvars and the capacity name from
# the Terraform outputs. Pass them explicitly if you don't have the state set up:
#   bash scripts/fabric.sh pause <resource-group> <capacity-name>
#
# Pausing doesn't change anything Terraform manages, so plan/apply are unaffected.
# Needs Contributor (or Owner) on the resource group.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

die() { echo "ERROR: $*" >&2; exit 1; }
azv() { az "$@" | tr -d '\r'; }

ACTION="${1:-}"
RG="${2:-}"
CAPACITY="${3:-}"

[[ "$ACTION" =~ ^(status|pause|resume)$ ]] || die "Usage: bash scripts/fabric.sh status|pause|resume [<resource-group> <capacity-name>]"
command -v az >/dev/null || die "Azure CLI (az) not found."
az account show >/dev/null 2>&1 || die "Not signed in. Run 'az login' first."

if [[ -z "$RG" ]]; then
  [[ -f "$REPO_ROOT/terraform/terraform.tfvars" ]] || die "No terraform/terraform.tfvars. Pass the resource group and capacity name."
  RG="$(sed -n 's/^resource_group_name *= *"\(.*\)".*/\1/p' "$REPO_ROOT/terraform/terraform.tfvars" | head -n1)"
fi
if [[ -z "$CAPACITY" ]]; then
  CAPACITY="$(terraform -chdir="$REPO_ROOT/terraform" output -raw fabric_capacity_name 2>/dev/null || true)"
  [[ -n "$CAPACITY" && "$CAPACITY" != "null" ]] || die "Could not read fabric_capacity_name from Terraform. Pass the resource group and capacity name."
fi

ID="$(azv resource show -g "$RG" -n "$CAPACITY" --resource-type Microsoft.Fabric/capacities --query id -o tsv)"
state() { azv resource show --ids "$ID" --query properties.state -o tsv; }

case "$ACTION" in
  status) echo "$CAPACITY: $(state)" ;;
  pause)
    [[ "$(state)" == "Paused" ]] && { echo "$CAPACITY is already paused."; exit 0; }
    az resource invoke-action --action suspend --ids "$ID" --output none
    echo "$CAPACITY: $(state)"
    ;;
  resume)
    [[ "$(state)" == "Active" ]] && { echo "$CAPACITY is already running."; exit 0; }
    az resource invoke-action --action resume --ids "$ID" --output none
    echo "$CAPACITY: $(state)"
    ;;
esac
