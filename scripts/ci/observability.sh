#!/usr/bin/env bash
# RailShack · logs and traces · SPDX-License-Identifier: Apache-2.0
# CI only: runs Loki, Tempo and Alloy in Docker with the exact config and user from helm/observability,
# so a broken config fails CI instead of the cluster.
#   observability.sh start   before the services: Prometheus, Loki, Tempo
#   observability.sh logs    after the services: Alloy, reading .run/logs
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; OUT="$ROOT/.run/obs"; mkdir -p "$OUT"
image() { yq ".$1.image" "$ROOT/helm/observability/values.yaml"; }
config() { CM="$1-config" KEY="$2" yq 'select(.kind == "ConfigMap" and .metadata.name == strenv(CM)) | .data[strenv(KEY)]' "$OUT/rendered.yaml" > "$OUT/$2"; }
run() { local name=$1 uid=$2; shift 2
  docker run -d --name "$name" --network obs --user "$uid:$uid" --read-only --cap-drop ALL --security-opt no-new-privileges \
    --tmpfs "/data:uid=$uid,gid=$uid" --tmpfs /tmp "$@"; }
ready() { for _ in $(seq 1 90); do curl -sf "$2" >/dev/null && { echo "✅ $1 ready"; return; }; sleep 1; done; docker logs --tail 40 "$1"; exit 1; }

if [ "$1" = start ]; then
  helm template observability "$ROOT/helm/observability" -n monitoring \
    --set prometheusRemoteWriteUrl=http://prometheus:9090/api/v1/write > "$OUT/rendered.yaml"
  config loki loki.yaml; config tempo tempo.yaml; config alloy config.alloy
  chmod -R a+rX "$ROOT/.run"
  docker network create obs
  docker run -d --name prometheus --network obs -p 9090:9090 prom/prometheus:v3.5.0 \
    --config.file=/etc/prometheus/prometheus.yml --web.enable-remote-write-receiver
  run loki 10001 -p 3100:3100 -v "$OUT/loki.yaml:/etc/loki/loki.yaml:ro" "$(image loki)" -config.file=/etc/loki/loki.yaml
  run tempo 10001 -p 3200:3200 -p 4318:4318 -v "$OUT/tempo.yaml:/etc/tempo/tempo.yaml:ro" "$(image tempo)" -config.file=/etc/tempo/tempo.yaml
  ready loki http://localhost:3100/ready; ready tempo http://localhost:3200/ready; ready prometheus http://localhost:9090/-/ready
else
  docker run --rm -e NODE_NAME=ci -v "$OUT/config.alloy:/c.alloy:ro" "$(image alloy)" validate /c.alloy
  # Same processing as the cluster; only the source differs (files here, the Kubernetes API there).
  { echo 'loki.source.file "ci" {'; echo '  targets = ['
    for f in "$ROOT"/.run/logs/*.log; do n=$(basename "$f" .log)
      echo "    {__path__ = \"/logs/$n.log\", namespace = \"railshack\", app = \"$n\", service_name = \"$n\"},"; done
    echo '  ]'; echo '  forward_to = [loki.process.railshack.receiver]'; echo '}'
    sed -n '/^loki.process/,$p' "$OUT/config.alloy"; } > "$OUT/ci.alloy"
  chmod -R a+rX "$ROOT/.run"
  run alloy 473 -p 12345:12345 -v "$OUT/ci.alloy:/etc/alloy/config.alloy:ro" -v "$ROOT/.run/logs:/logs:ro" "$(image alloy)" \
    run /etc/alloy/config.alloy --storage.path=/data --server.http.listen-addr=0.0.0.0:12345 --disable-reporting
  ready alloy http://localhost:12345/-/ready
fi
