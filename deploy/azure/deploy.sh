#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
# Subscription: THEA_AZURE_SUBSCRIPTION here or in .env, otherwise the one the Azure CLI is using.
fail() { printf '%s\n' "$*" >&2; exit 1; }
command -v az >/dev/null || fail 'The Azure CLI is not installed: https://aka.ms/install-azure-cli'
az account get-access-token --output none 2>/dev/null || fail 'The Azure CLI is not signed in. Run: az login'
[ -f thea.bicepparam ] || fail 'Copy example.bicepparam to thea.bicepparam and fill in your own values.'
subscription=${THEA_AZURE_SUBSCRIPTION:-$(sed -n 's/^THEA_AZURE_SUBSCRIPTION=//p' ../../.env 2>/dev/null | tail -n 1)}
subscription=${subscription:-$(az account show --query id --output tsv)}
group=${THEA_AZURE_GROUP:-rg-thea}
args=(
  --subscription "$subscription"
  --resource-group "$group"
  --name thea-foundry
  --parameters thea.bicepparam
  --mode Incremental
)

case "${1:-what-if}" in
  what-if)
    az deployment group what-if "${args[@]}"
    ;;
  validate)
    az deployment group validate "${args[@]}"
    ;;
  apply)
    # Azure displays a fresh what-if and asks for confirmation before writing.
    az deployment group create "${args[@]}" --confirm-with-what-if
    ;;
  *)
    printf 'Usage: %s [what-if|validate|apply]\n' "$0" >&2
    exit 2
    ;;
esac
