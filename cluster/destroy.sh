#!/usr/bin/env bash
# RailShack · SPDX-License-Identifier: Apache-2.0
# Deletes the app, its load balancers and disks, then the cluster and its network, and checks nothing is left.
# The order matters: Kubernetes must delete its load balancers and disks while the cluster still exists.
# Used by the "4 - Destroy cluster" workflow. Needs: CLUSTER, REGION, CONFIRM (must equal CLUSTER), SELF_ROLE_ARN.
set -euo pipefail
: "${CLUSTER:?}" "${REGION:?}" "${SELF_ROLE_ARN:?}"
[ "${CONFIRM:-}" = "$CLUSTER" ] || { echo "::error::Confirmation does not match. Type the cluster name ($CLUSTER) to delete it."; exit 1; }
export AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""
STACK="eksctl-$CLUSTER-cluster"; PAUSE="${PAUSE:-15}"

stack_field() {
  local out
  if out="$(aws cloudformation describe-stacks --stack-name "$STACK" --query "Stacks[0].$1" --output text 2>&1)"; then echo "$out"
  elif grep -q 'does not exist' <<<"$out"; then echo GONE
  else echo "::error::$out" >&2; return 1; fi
}
cluster_exists() {
  local names; names="$(aws eks list-clusters --query 'clusters[]' --output text)" || exit 1
  tr '[:space:]' '\n' <<<"$names" | grep -qx "$CLUSTER"
}

# Check this before touching anything, so a protected cluster is left completely intact.
if [ "$(stack_field EnableTerminationProtection)" = True ]; then
  if [ "${DISABLE_PROTECTION:-false}" != true ]; then
    echo "::error::Termination protection is on, so nothing was deleted. Run this again with 'Turn off termination protection' ticked if you are sure."; exit 1
  fi
  aws cloudformation update-termination-protection --no-enable-termination-protection --stack-name "$STACK" >/dev/null
fi

VPC="$(aws ec2 describe-vpcs --filters "Name=tag:aws:cloudformation:stack-name,Values=$STACK" --query 'Vpcs[0].VpcId' --output text)"
if cluster_exists; then
  out="$(aws eks create-access-entry --cluster-name "$CLUSTER" --principal-arn "$SELF_ROLE_ARN" 2>&1)" \
    || grep -q ResourceInUseException <<<"$out" || { echo "::error::$out"; exit 1; }
  aws eks associate-access-policy --cluster-name "$CLUSTER" --principal-arn "$SELF_ROLE_ARN" --access-scope type=cluster \
    --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy >/dev/null
  aws eks update-kubeconfig --name "$CLUSTER" >/dev/null
  for i in $(seq 1 12); do kubectl auth can-i delete ingress -A >/dev/null 2>&1 && break   # new access takes a few seconds
    [ "$i" = 12 ] && { echo "::error::No access to the cluster. Nothing was deleted."; exit 1; }; sleep "$PAUSE"; done

  echo "▶ 1/4 load balancers"
  kubectl delete ingress -A --all --timeout=10m
  kubectl get svc -A -o json | jq -r '.items[] | select(.spec.type == "LoadBalancer") | .metadata.namespace + " " + .metadata.name' > /tmp/lbs
  while read -r ns name; do kubectl delete svc "$name" -n "$ns" --timeout=10m </dev/null; done < /tmp/lbs

  echo "▶ 2/4 app, monitoring and disks"
  for r in "railshack railshack" "observability monitoring" "monitoring monitoring"; do read -r name ns <<<"$r"
    helm uninstall "$name" -n "$ns" --ignore-not-found --wait --timeout 10m; done
  kubectl delete pvc -A --all --timeout=10m
  for i in $(seq 1 40); do
    left="$(kubectl get pv -o json | jq '[.items[] | select(.spec.persistentVolumeReclaimPolicy == "Delete")] | length')"
    [ "$left" = 0 ] && break
    [ "$i" = 40 ] && { echo "::error::$left disk(s) are still being deleted. The cluster was kept so they are not lost. Run this again."; exit 1; }
    sleep "$PAUSE"; done

  echo "▶ 3/4 cluster (about 10 minutes)"
  # The network stack often fails to delete on the first try (EKS still holds a security group or network
  # interfaces). Carry on to step 4, which retries it and removes those leftovers, instead of stopping here.
  eksctl delete cluster --name "$CLUSTER" --region "$REGION" --disable-nodegroup-eviction --wait \
    || echo "::warning::eksctl could not delete everything. Cleaning up the leftovers in step 4."
else
  echo "Cluster $CLUSTER does not exist. Checking for leftovers."
fi

echo "▶ 4/4 leftovers"
tries=0
for i in $(seq 1 80); do
  status="$(stack_field StackStatus)"
  case "$status" in
    GONE) break ;;
    DELETE_IN_PROGRESS) ;;
    *) tries=$((tries + 1))
       if [ "$tries" -gt 3 ]; then
         echo "::error::The network stack could not be deleted:"
         aws cloudformation describe-stack-events --stack-name "$STACK" --output text \
           --query "StackEvents[?ResourceStatus=='DELETE_FAILED'].[LogicalResourceId,ResourceStatusReason]" | head -10
         exit 1
       fi
       aws cloudformation delete-stack --stack-name "$STACK" ;;
  esac
  # EKS can leave its own security group behind, which blocks deleting the network.
  if [[ "$VPC" == vpc-* ]]; then
    sg="$(aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC" "Name=group-name,Values=eks-cluster-sg-$CLUSTER-*" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || true)"
    if [[ "$sg" == sg-* ]]; then aws ec2 delete-security-group --group-id "$sg" >/dev/null 2>&1 || true; fi
  fi
  [ "$i" = 80 ] && { echo "::error::The network stack is still $status."; exit 1; }
  sleep "$PAUSE"
done
cluster_exists && { echo "::error::The cluster still exists."; exit 1; }
disks="$(aws ec2 describe-volumes --filters "Name=tag:eks:eks-cluster-name,Values=$CLUSTER" --query 'Volumes[].VolumeId' --output text)"
[ -z "$disks" ] || { echo "::error::These disks are still there and cost money: $disks"; exit 1; }
echo "🎉 Cluster, network, load balancers and disks are gone."
