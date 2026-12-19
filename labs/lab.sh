#!/usr/bin/env bash
# RailShack performance labs · SPDX-License-Identifier: Apache-2.0
# Breaks one thing at a time in YOUR OWN practice cluster, so you can find it with Grafana and kubectl.
#   bash labs/lab.sh start <3-9>      break something        bash labs/lab.sh reset    undo every lab
#   bash labs/lab.sh mystery          break a secret thing   bash labs/lab.sh reveal   show the answer
#   bash labs/lab.sh load [users] [time]   steady traffic, e.g. load 10 5m (50 users at most)
#   bash labs/lab.sh stop-load        stop the traffic       bash labs/lab.sh status   pods that are not healthy
set -euo pipefail
NS=railshack; HERE="$(cd "$(dirname "$0")" && pwd)"; SECRET="${HOME}/.railshack-mystery"
k() { kubectl -n "$NS" "$@"; }
case "$(kubectl config current-context 2>/dev/null || true)" in
  *railshack*) ;;
  *) echo "STOP: kubectl is not connected to the railshack cluster. Run: aws eks update-kubeconfig --name railshack --region ap-south-1"; exit 1 ;;
esac

image_of() { k get deploy "$1" -o jsonpath='{.spec.template.spec.containers[0].image}'; }
sql() { k exec postgres-0 -c postgres -- psql -U railshack -d railshack -v ON_ERROR_STOP=1 -Atc "$1"; }

break_it() {
  case "$1" in
    3) k set env deploy/fares LATENCY_MS=800 ;;
    4) k set env deploy/offers FAIL_RATE=0.5 ;;
    5) k set env deploy/notifications LATENCY_MS=4000 ;;
    6) local image; image="$(image_of offers)"
       [[ "$image" == *:lab-missing-tag ]] || k annotate deploy/offers labs/original-image="$image" --overwrite
       k set image deploy/offers offers="${image%:*}:lab-missing-tag" ;;
    7) k set resources deploy/feedback -c feedback --requests=cpu=25m,memory=16Mi --limits=memory=24Mi ;;
    8) k exec postgres-0 -c postgres -- sh -c "PGAPPNAME=lab8 nohup psql -U railshack -d railshack -c 'BEGIN; LOCK TABLE bookings IN ACCESS EXCLUSIVE MODE; SELECT pg_sleep(600); COMMIT;' >/dev/null 2>&1 &" ;;
    9) k scale deploy/redis --replicas=0 ;;
    *) echo "Labs you can start: 3 4 5 6 7 8 9. The others are in labs/README.md and break nothing." >&2; exit 1 ;;
  esac >/dev/null
}

reset_all() {
  k set env deploy/fares deploy/offers deploy/notifications LATENCY_MS- FAIL_RATE- >/dev/null
  local original; original="$(k get deploy offers -o jsonpath='{.metadata.annotations.labs/original-image}')"
  if [[ "$(image_of offers)" == *:lab-missing-tag ]]; then
    [ -n "$original" ] || { echo "STOP: the original offers image is unknown. Run the CD workflow to repair it."; exit 1; }
    k set image deploy/offers offers="$original" >/dev/null
  fi
  k annotate deploy/offers labs/original-image- >/dev/null
  k set resources deploy/feedback -c feedback --requests=cpu=25m,memory=64Mi --limits=memory=192Mi >/dev/null
  sql "SELECT count(pg_terminate_backend(pid)) FROM pg_stat_activity WHERE application_name = 'lab8'" >/dev/null
  k scale deploy/redis --replicas=1 >/dev/null
  for d in fares offers notifications feedback redis; do k rollout status "deploy/$d" --timeout=5m >/dev/null; done
  rm -f "$SECRET"; echo "✅ Everything is back to normal. Wait 5 minutes before the next lab, so the graphs are clean."
}

case "${1:-}" in
  start) break_it "${2:-}"; echo "💥 Lab $2 is running ($(date -u +%H:%M) UTC). Investigate, then run: bash labs/lab.sh reset" ;;
  mystery)
    [ -f "$SECRET" ] && { echo "A mystery is already running. Use reveal or reset first."; exit 1; }
    n=$((RANDOM % 7 + 3)); break_it "$n"; printf '%s' "$n" | base64 > "$SECRET"
    echo "🕵  Something broke at $(date -u +%H:%M) UTC. Find it and write the RCA before you run: bash labs/lab.sh reveal" ;;
  reveal) [ -f "$SECRET" ] && echo "It was lab $(base64 -d < "$SECRET"). Compare with the answer in labs/README.md, then run reset." || echo "No mystery is running." ;;
  reset) reset_all ;;
  load)
    users="${2:-10}" hold="${3:-5m}"
    [[ "$users" =~ ^[0-9]+$ ]] && [ "$users" -ge 1 ] && [ "$users" -le 50 ] || { echo "STOP: users must be 1 to 50 (more would add paid nodes)"; exit 1; }
    [[ "$hold" =~ ^([1-9]|[12][0-9]|30)m$ ]] || { echo "STOP: time must be 1m to 30m"; exit 1; }
    k delete job lab-load --ignore-not-found >/dev/null
    k create configmap lab-k6 --from-file="$HERE/../loadtest/blackfriday.js" --dry-run=client -o yaml | k apply -f - >/dev/null
    k apply -f - >/dev/null <<YAML
apiVersion: batch/v1
kind: Job
metadata: { name: lab-load }
spec:
  backoffLimit: 0
  template:
    metadata: { labels: { app.kubernetes.io/name: lab-load } }
    spec:
      restartPolicy: Never
      automountServiceAccountToken: false
      containers:
        - name: k6
          image: grafana/k6:1.3.0
          args: [run, --quiet, /scripts/blackfriday.js]
          env:
            - { name: BASE_URL, value: "http://frontend:8080" }
            - { name: PEAK_VUS, value: "$users" }
            - { name: WARMUP, value: 20s }
            - { name: RAMP, value: 20s }
            - { name: HOLD, value: $hold }
            - { name: COOLDOWN, value: 10s }
          resources: { requests: { cpu: 100m, memory: 128Mi }, limits: { memory: 512Mi } }
          volumeMounts: [{ name: script, mountPath: /scripts }]
      volumes: [{ name: script, configMap: { name: lab-k6 } }]
YAML
    echo "🚦 $users users for $hold. Results at the end: kubectl logs -n $NS job/lab-load" ;;
  stop-load) k delete job lab-load --ignore-not-found ;;
  status) k get pods --no-headers | awk '{ split($2, r, "/"); if (r[1] != r[2] && $3 != "Completed") { print; bad = 1 } } END { if (!bad) print "All pods are healthy" }' ;;
  *) sed -n '4,7p' "$0" | sed 's/^# *//' ;;
esac
