#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
subscription='5f05718a-d5ee-47cd-a76c-1696d30947ec'
group='rg-thea'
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
