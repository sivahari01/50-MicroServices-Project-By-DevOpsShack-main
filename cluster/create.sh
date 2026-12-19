#!/usr/bin/env bash
# RailShack · SPDX-License-Identifier: Apache-2.0
# Creates the EKS cluster and gives the people and roles that need it access. Safe to run again.
# Used by the "1 - Create cluster" workflow. Needs: CLUSTER, REGION, DEPLOYER_ROLE_ARN; optional: ADMIN_ARN.
set -euo pipefail
: "${CLUSTER:?}" "${REGION:?}" "${DEPLOYER_ROLE_ARN:?AWS_ROLE_ARN secret is not set}"
export AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""
HERE="$(cd "$(dirname "$0")" && pwd)"; STACK="eksctl-$CLUSTER-cluster"

clusters="$(aws eks list-clusters --query 'clusters[]' --output text)"
if tr '[:space:]' '\n' <<<"$clusters" | grep -qx "$CLUSTER"; then
  echo "Cluster $CLUSTER already exists: only checking access."
else
  if out="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>&1)"; then
    echo "::error::The cluster is gone but its old network stack $STACK is still there ($out). Run '4 - Destroy cluster' first."; exit 1
  elif ! grep -q 'does not exist' <<<"$out"; then echo "::error::$out"; exit 1; fi
  config="$(mktemp)"
  yq '.metadata.name = strenv(CLUSTER) | .metadata.region = strenv(REGION)' "$HERE/eks-auto-mode.yaml" > "$config"
  eksctl create cluster -f "$config"
fi
aws eks wait cluster-active --name "$CLUSTER"

grant() {   # grant <who> <arn>
  local out
  out="$(aws eks create-access-entry --cluster-name "$CLUSTER" --principal-arn "$2" 2>&1)" \
    || grep -q ResourceInUseException <<<"$out" || { echo "::error::Could not give $1 access: $out"; exit 1; }
  aws eks associate-access-policy --cluster-name "$CLUSTER" --principal-arn "$2" --access-scope type=cluster \
    --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy >/dev/null
  echo "✅ $1 can use the cluster"
}
grant "The CD workflow" "$DEPLOYER_ROLE_ARN"
if [ -n "${ADMIN_ARN:-}" ]; then grant "Your own AWS user" "$ADMIN_ARN"
else echo "::warning::CLUSTER_ADMIN_ARN is not set, so your own AWS user cannot use kubectl on this cluster."; fi
echo "🎉 Cluster $CLUSTER is ready. It costs money until you run '4 - Destroy cluster'."
