#!/usr/bin/env bash
# Share backend.hcl and terraform/terraform.tfvars through the state storage account,
# so they never go into git (the repository can be public).
#
#   bash bootstrap/config.sh pull <state-account>   # download the team's config
#   bash bootstrap/config.sh push [<state-account>] # upload after editing (defaults to backend.hcl)
#
# Needs `az login` and "Storage Blob Data Contributor" on the state account
# (bootstrap.sh grants it to the team).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CONTAINER="config"
FILES=("backend.hcl" "terraform/terraform.tfvars")

die() { echo "ERROR: $*" >&2; exit 1; }
blob_name() { basename "$1"; }

account_from_backend() {
  [[ -f "$REPO_ROOT/backend.hcl" ]] || die "No backend.hcl; pass the state account name."
  sed -n 's/^storage_account_name *= *"\(.*\)".*/\1/p' "$REPO_ROOT/backend.hcl" | head -n1
}

# Data-plane calls can return 403 for a few minutes after a role assignment.
# Retries quietly, then shows the real error on the last attempt.
with_retry() {
  local attempt
  for attempt in 1 2 3 4 5 6 7 8 9; do
    if "$@" 2>/dev/null; then return 0; fi
    echo "  Not authorised yet (attempt $attempt/10). Role assignments can take a few minutes; retrying in 20s..."
    sleep 20
  done
  "$@"
}

push() {
  local sa="$1" f
  for f in "${FILES[@]}"; do
    [[ -f "$REPO_ROOT/$f" ]] || die "$f not found. Run bootstrap/bootstrap.sh first."
  done
  for f in "${FILES[@]}"; do
    with_retry az storage blob upload \
      --auth-mode login \
      --account-name "$sa" \
      --container-name "$CONTAINER" \
      --name "$(blob_name "$f")" \
      --file "$REPO_ROOT/$f" \
      --overwrite true \
      --output none || die "Upload of $f failed. Check your access to $sa."
    echo "  Uploaded $f"
  done
}

pull() {
  local sa="$1" f tmp a
  tmp="$(mktemp -d)"
  for f in "${FILES[@]}"; do
    with_retry az storage blob download \
      --auth-mode login \
      --account-name "$sa" \
      --container-name "$CONTAINER" \
      --name "$(blob_name "$f")" \
      --file "$tmp/$(blob_name "$f")" \
      --output none || die "Download of $f failed. Check your access to $sa."
  done
  for f in "${FILES[@]}"; do
    if [[ -f "$REPO_ROOT/$f" ]] && ! cmp -s "$tmp/$(blob_name "$f")" "$REPO_ROOT/$f"; then
      read -r -p "  $f differs from the shared copy. Replace it? [y/N]: " a
      [[ "$a" =~ ^[Yy]$ ]] || { echo "  Kept local $f"; continue; }
    fi
    cp "$tmp/$(blob_name "$f")" "$REPO_ROOT/$f"
    echo "  Pulled $f"
  done
}

command -v az >/dev/null || die "Azure CLI (az) not found."
az account show >/dev/null 2>&1 || die "Not signed in. Run 'az login' first."

case "${1:-}" in
  push) push "${2:-$(account_from_backend)}" ;;
  pull) [[ -n "${2:-}" ]] || die "Usage: bash bootstrap/config.sh pull <state-account>"; pull "$2" ;;
  *) die "Usage: bash bootstrap/config.sh push [<state-account>] | pull <state-account>" ;;
esac
