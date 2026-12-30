#!/usr/bin/env bash
# Create the lab12 policy definitions and the lab12-baseline initiative in the current
# subscription, then assign the initiative to a resource group.
# Run by the pipeline's Infrastructure stage (AzureCLI@2), or by hand after az login.
# usage: policy/deploy_policies.sh <resource-group>
set -euo pipefail
cd "$(dirname "$0")"

rg=${1:?usage: deploy_policies.sh <resource-group>}
sub=$(az account show --query id -o tsv)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for file in definitions/*.json; do
  name=$(jq -r .name "$file")
  jq .properties.policyRule "$file" >"$tmp/rule.json"
  jq .properties.parameters "$file" >"$tmp/params.json"
  az policy definition create --name "$name" \
    --display-name "$(jq -r .properties.displayName "$file")" \
    --description "$(jq -r .properties.description "$file")" \
    --mode "$(jq -r .properties.mode "$file")" \
    --metadata "category=$(jq -r .properties.metadata.category "$file")" "version=1.0.0" \
    --rules "$tmp/rule.json" --params "$tmp/params.json" --output none
  echo "ok: policy definition $name"
done

sed "s/{subscriptionId}/$sub/g" initiative.json | jq .properties.policyDefinitions >"$tmp/definitions.json"
jq .properties.parameters initiative.json >"$tmp/set-params.json"
az policy set-definition create --name lab12-baseline \
  --display-name "$(jq -r .properties.displayName initiative.json)" \
  --definitions "$tmp/definitions.json" --params "$tmp/set-params.json" --output none
echo "ok: initiative lab12-baseline"

scope=$(az group show --name "$rg" --query id -o tsv)
az policy assignment create --name lab12-baseline --display-name "Lab 12 baseline" \
  --policy-set-definition lab12-baseline --scope "$scope" --params assignment.parameters.json --output none
echo "ok: lab12-baseline assigned to resource group $rg"

az policy state summarize --resource-group "$rg" --query "results.nonCompliantResources" -o tsv
