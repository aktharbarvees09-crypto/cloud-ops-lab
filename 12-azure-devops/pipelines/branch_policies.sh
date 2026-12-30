#!/usr/bin/env bash
# Branch protection for main in Azure Repos, set with the Azure DevOps CLI:
#   - every change needs 2 approvals, and the author cannot approve their own change
#   - approvals reset when new commits are pushed
#   - the pull request build (azure-pipelines.yml, Build stage) must pass
#   - all review comments must be resolved, and a work item must be linked
#   - only squash merges, so main keeps one commit per change
#
# Needs: az CLI with the azure-devops extension (az extension add --name azure-devops), az login,
# and ORG_URL, PROJECT, REPO_ID, BUILD_DEFINITION_ID in the environment.
# usage: pipelines/branch_policies.sh
set -euo pipefail

: "${ORG_URL:?set ORG_URL, e.g. https://dev.azure.com/your-org}"
: "${PROJECT:?set PROJECT}"
: "${REPO_ID:?set REPO_ID (az repos show --repository <name> --query id -o tsv)}"
: "${BUILD_DEFINITION_ID:?set BUILD_DEFINITION_ID (az pipelines show --name <pipeline> --query id -o tsv)}"
BRANCH=${BRANCH:-main}

az devops configure --defaults organization="$ORG_URL" project="$PROJECT"

az repos policy approver-count create \
  --repository-id "$REPO_ID" --branch "$BRANCH" --blocking true --enabled true \
  --minimum-approver-count 2 --creator-vote-counts false --allow-downvotes false --reset-on-source-push true

az repos policy build create \
  --repository-id "$REPO_ID" --branch "$BRANCH" --blocking true --enabled true \
  --build-definition-id "$BUILD_DEFINITION_ID" --display-name "PR build" \
  --manual-queue-only false --queue-on-source-update-only true --valid-duration 720

az repos policy comment-required create \
  --repository-id "$REPO_ID" --branch "$BRANCH" --blocking true --enabled true

az repos policy work-item-linking create \
  --repository-id "$REPO_ID" --branch "$BRANCH" --blocking true --enabled true

az repos policy merge-strategy create \
  --repository-id "$REPO_ID" --branch "$BRANCH" --blocking true --enabled true \
  --allow-squash true --allow-no-fast-forward false --allow-rebase false --allow-rebase-merge false

az repos policy list --repository-id "$REPO_ID" --branch "$BRANCH" \
  --query "[].{policy: type.displayName, blocking: isBlocking}" -o table
