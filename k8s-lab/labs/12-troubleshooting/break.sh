#!/usr/bin/env bash
# Deploys the six broken apps into namespace "drill" (re-run any time to start over).
set -euo pipefail
cd "$(dirname "$0")"
kubectl delete ns drill --ignore-not-found --wait=true >/dev/null
kubectl apply -f broken.yaml
echo
echo "Six tickets are open in namespace 'drill'. Start with:  kubectl get pods -n drill"
