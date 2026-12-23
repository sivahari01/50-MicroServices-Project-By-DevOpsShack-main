#!/usr/bin/env bash
# Installs kind and k9s, and sets up shell helpers. Runs once when the Codespace is created.
# kubectl, helm and docker come from the dev container features.
set -euo pipefail

ARCH=$(uname -m); case "$ARCH" in x86_64) ARCH=amd64 ;; aarch64|arm64) ARCH=arm64 ;; esac

if ! command -v kind >/dev/null; then
  echo ">> Installing kind"
  curl -fsSLo /tmp/kind "https://kind.sigs.k8s.io/dl/latest/kind-linux-${ARCH}"
  sudo install -m 0755 /tmp/kind /usr/local/bin/kind
fi

if ! command -v k9s >/dev/null; then
  echo ">> Installing k9s (optional terminal UI)"
  if curl -fsSLo /tmp/k9s.tgz "https://github.com/derailed/k9s/releases/latest/download/k9s_Linux_${ARCH}.tar.gz"; then
    tar -xzf /tmp/k9s.tgz -C /tmp k9s && sudo install -m 0755 /tmp/k9s /usr/local/bin/k9s
  else
    echo "   k9s download failed — skipping (not needed for the labs)"
  fi
fi

LAB_DIR=$(cd "$(dirname "$0")/.." && pwd)
if ! grep -q "k8s-lab helpers" ~/.bashrc; then
  cat >> ~/.bashrc <<EOF

# --- k8s-lab helpers ---
source <(kubectl completion bash)
alias k=kubectl
complete -o default -F __start_kubectl k
export do="--dry-run=client -o yaml"   # usage: k run web --image=nginx \$do > pod.yaml
export LAB=$LAB_DIR
alias verify="bash $LAB_DIR/bin/verify.sh"
alias cluster="bash $LAB_DIR/setup/cluster.sh"
cd $LAB_DIR
EOF
fi

echo ">> Versions"
docker --version || true
kubectl version --client || true
helm version --short || true
kind version || true
echo ">> Done. The cluster is created by 'cluster up' (runs automatically when the Codespace starts)."
