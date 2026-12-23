#!/usr/bin/env bash
# Calls the app through the ingress every 0.2 s and counts failures — run it DURING a release.
# usage: bash zero-downtime-check.sh [host] [seconds]
HOST=${1:-shop.local}; SECS=${2:-90}
URL="http://localhost:8081/version.txt"
ok=0; fail=0; declare -A seen
end=$((SECONDS+SECS))
echo "Calling $URL (Host: $HOST) for ${SECS}s — start your release now. Ctrl+C to stop early."
trap 'summary; exit' INT
summary(){
  echo; echo "──────── result ────────"
  echo "requests: $((ok+fail))   ok: $ok   failed: $fail"
  for v in "${!seen[@]}"; do echo "  version $v answered ${seen[$v]} times"; done
  [ "$fail" -eq 0 ] && echo "✅ zero downtime" || echo "❌ $fail failed requests during the release"
}
while [ $SECONDS -lt $end ]; do
  out=$(curl -s -m 2 -w ' %{http_code}' -H "Host: $HOST" "$URL")
  code=${out##* }; body=${out% *}; body=$(echo "$body" | tr -d '[:space:]')
  if [ "$code" = "200" ]; then ok=$((ok+1)); seen[$body]=$(( ${seen[$body]:-0} + 1 )); else fail=$((fail+1)); echo "  ✕ HTTP $code at $(date +%T)"; fi
  printf "\r ok=%d failed=%d last=%s   " "$ok" "$fail" "$body"
  sleep 0.2
done
summary
