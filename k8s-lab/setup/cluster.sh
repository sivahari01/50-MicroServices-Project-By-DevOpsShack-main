#!/usr/bin/env bash
# cluster [up] | down | reset | status      (no argument = up)
# Creates/deletes the local kind cluster used by every lab. "up" is safe to run any time.
set -euo pipefail
DIR=$(cd "$(dirname "$0")" && pwd)
NAME=lab

wait_docker(){ for i in $(seq 1 30); do docker info >/dev/null 2>&1 && return 0; sleep 2; done; echo "Docker is not running"; exit 1; }

command -v kind >/dev/null || { echo "kind is not installed. Run: bash $DIR/install-tools.sh"; exit 1; }

case "${1:-up}" in
  up)
    wait_docker
    if kind get clusters 2>/dev/null | grep -qx "$NAME"; then
      echo ">> Cluster '$NAME' already exists"
      # after a Codespace restart the node containers may be stopped
      docker start $(docker ps -aq --filter "label=io.x-k8s.kind.cluster=$NAME") >/dev/null 2>&1 || true
    else
      echo ">> Creating cluster '$NAME' (1-2 minutes)"
      kind create cluster --config "$DIR/kind-cluster.yaml" --wait 120s
    fi
    kubectl cluster-info --context "kind-$NAME"
    kubectl get nodes -o wide
    ;;
  down)
    kind delete cluster --name "$NAME"
    ;;
  reset)
    kind delete cluster --name "$NAME" || true
    kind create cluster --config "$DIR/kind-cluster.yaml" --wait 120s
    kubectl get nodes
    ;;
  status)
    kind get clusters
    kubectl get nodes 2>/dev/null || echo "No cluster. Run: bash $DIR/cluster.sh up"
    ;;
  *) echo "usage: cluster up|down|reset|status"; exit 1 ;;
esac
