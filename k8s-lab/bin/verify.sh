#!/usr/bin/env bash
# verify <lab number>  — checks the state you should have at the end of a lab (before its clean-up step).
LAB_DIR=$(cd "$(dirname "$0")/.." && pwd)
n=${1:-}; n=${n#0}
[ -z "$n" ] && { echo "usage: verify <01..13>"; exit 1; }
P=0; F=0
pass(){ printf "  \e[32m✔\e[0m %s\n" "$1"; P=$((P+1)); }
fail(){ printf "  \e[31m✘\e[0m %s\n" "$1"; F=$((F+1)); }
check(){ local msg=$1; shift; if "$@" >/dev/null 2>&1; then pass "$msg"; else fail "$msg"; fi; }
jp(){ kubectl get "$@" 2>/dev/null; }
podPhase(){ [ "$(jp pod "$1" ${2:+-n $2} -o jsonpath='{.status.phase}')" = "${3:-Running}" ]; }
deployReady(){ local want got; want=$(jp deploy "$1" ${2:+-n $2} -o jsonpath='{.spec.replicas}'); got=$(jp deploy "$1" ${2:+-n $2} -o jsonpath='{.status.readyReplicas}'); [ -n "$want" ] && [ "$want" = "$got" ]; }
endpoints(){ [ -n "$(jp endpointslices ${2:+-n $2} -l kubernetes.io/service-name="$1" -o jsonpath='{.items[*].endpoints[*].addresses[*]}')" ]; }
incluster(){ kubectl run "v-$RANDOM" ${3:+-n $3} --rm -i --quiet --restart=Never --image=busybox:1.36 --command -- wget -qO- -T 3 "$1" 2>/dev/null | grep -qi "$2"; }

echo "Lab $(printf %02d "$n")"
case $n in
 1) check "pod 'web' is Running"                      podPhase web
    check "pod 'web' runs nginx:1.27"                 bash -c "[ \"\$(kubectl get pod web -o jsonpath='{.spec.containers[0].image}')\" = nginx:1.27 ]"
    check "pod 'httpd' is Running"                    podPhase httpd
    check "pod 'web-sidecar' has 2/2 containers ready" bash -c "[ \"\$(kubectl get pod web-sidecar -o jsonpath='{.status.containerStatuses[*].ready}')\" = 'true true' ]" ;;
 2) check "namespaces dev and prod exist"             kubectl get ns dev prod
    check "pod 'web' in dev has label env=dev or qa"  bash -c "kubectl get pod web -n dev -o jsonpath='{.metadata.labels.env}' | grep -qE 'dev|qa'"
    check "quota 'dev-quota' exists in dev"           kubectl get quota dev-quota -n dev
    check "pod 'withlimits' Running in dev"           podPhase withlimits dev ;;
 3) check "deployment 'web' fully ready"              deployReady web
    check "deployment 'web' has ≥ 2 replicas"         bash -c "[ \$(kubectl get deploy web -o jsonpath='{.spec.replicas}') -ge 2 ]"
    check "pods are owned by a ReplicaSet"            bash -c "kubectl get pods -l app=web -o jsonpath='{.items[0].metadata.ownerReferences[0].kind}' | grep -q ReplicaSet" ;;
 4) check "service 'web' has endpoints"               endpoints web
    check "service 'httpd' has endpoints"             endpoints httpd
    check "http://web answers inside the cluster"     incluster http://web "nginx\|served by"
    check "http://httpd answers 'It works'"           incluster http://httpd "it works"
    check "NodePort 30080 reachable on localhost:8080" bash -c "curl -fs -m 3 localhost:8080 >/dev/null" ;;
 5) check "configmaps app-config and site-content"    kubectl get cm app-config site-content
    check "secret db-cred exists"                     kubectl get secret db-cred
    check "deployment 'site' fully ready"             deployReady site
    check "pod has DB_USER from the secret"           bash -c "kubectl exec deploy/site -- env | grep -q '^DB_USER=shop'"
    check "index.html served from the ConfigMap"      bash -c "kubectl exec deploy/site -- cat /usr/share/nginx/html/index.html | grep -qi configmap" ;;
 6) check "deployment 'shop' 4/4 ready"               deployReady shop
    check "rollout history has ≥ 3 revisions"         bash -c "[ \$(kubectl rollout history deploy/shop | grep -cE '^[0-9]+') -ge 3 ]"
    check "no pod stuck in ImagePullBackOff"          bash -c "! kubectl get pods -l app=shop | grep -q ImagePull"
    check "service 'shop' answers"                    incluster http://shop/version.txt "v" ;;
 7) check "deployment 'probe' 3/3 ready"              deployReady probe
    check "readiness + liveness probes configured"     bash -c "kubectl get deploy probe -o jsonpath='{.spec.template.spec.containers[0].readinessProbe.httpGet.path} {.spec.template.spec.containers[0].livenessProbe.httpGet.path}' | grep -q '/ready /alive'"
    check "slow-bad shows restarts (liveness killed it)" bash -c "kubectl get pods -l app=slow-bad -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}' | grep -qv '^0$'"
    check "slow-good is ready (startupProbe works)"   deployReady slow-good ;;
 8) check "metrics-server works (kubectl top)"        kubectl top nodes
    check "pod 'sized' Running"                       podPhase sized
    check "pod 'cpu-hog' Running (throttled, not killed)" podPhase cpu-hog
    check "pod 'too-big' Pending"                     podPhase too-big "" Pending
    check "pod 'mem-hog' fixed and Running"           podPhase mem-hog ;;
 9) check "Traefik controller ready"                  deployReady traefik traefik
    check "ingress 'paths' exists"                    kubectl get ingress paths
    check "localhost:8081/nginx → nginx"              bash -c "curl -fs -m 3 localhost:8081/nginx | grep -qi nginx"
    check "localhost:8081/httpd → httpd"              bash -c "curl -fs -m 3 localhost:8081/httpd | grep -qi 'it works'"
    check "Host: httpd.local routed"                  bash -c "curl -fs -m 3 -H 'Host: httpd.local' localhost:8081 | grep -qi 'it works'" ;;
10) check "HPA 'php-apache' exists"                   kubectl get hpa php-apache
    check "HPA reads CPU (not <unknown>)"             bash -c "kubectl get hpa php-apache -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}' | grep -qE '^[0-9]+$'"
    check "HPA scaled above 1 at some point"          bash -c "kubectl describe hpa php-apache | grep -q 'New size'" ;;
11) check "PVC docs-data Bound"                       bash -c "[ \"\$(kubectl get pvc docs-data -o jsonpath='{.status.phase}')\" = Bound ]"
    check "data survived the pod restart"             bash -c "kubectl exec deploy/docs -- cat /usr/local/apache2/htdocs/index.html | grep -qi 'saved on a PVC'"
    check "StatefulSet cache 2/2 ready"               bash -c "[ \"\$(kubectl get sts cache -o jsonpath='{.status.readyReplicas}')\" = 2 ]"
    check "cache-0 kept its data"                     bash -c "kubectl exec cache-0 -- cat /data/id | grep -q cache-0" ;;
12) bash "$LAB_DIR/labs/12-troubleshooting/check.sh" && P=$((P+6)) || F=$((F+1)) ;;
13) check "release shop deployed in shop-dev"         bash -c "helm status shop -n shop-dev | grep -q 'STATUS: deployed'"
    check "release shop deployed in shop-prod"        bash -c "helm status shop -n shop-prod | grep -q 'STATUS: deployed'"
    check "prod serves version 2.0.0"                 bash -c "curl -fs -m 3 -H 'Host: shop.local' localhost:8081/version.txt | grep -q 2.0.0"
    check "prod /api/ answers through nginx"          bash -c "curl -fs -m 3 -H 'Host: shop.local' localhost:8081/api/ | grep -q '\"env\":\"prod\"'"
    check "prod has HPA and PDB"                      kubectl get hpa/shop-web pdb/shop-web -n shop-prod
    check "prod history has a rolled-back release"    bash -c "helm history shop -n shop-prod | grep -qiE 'failed|rollback'" ;;
 *) echo "unknown lab"; exit 1 ;;
esac
echo "  → $P passed, $F failed"
[ $F -eq 0 ] && echo "  🎉 Lab complete." || echo "  Fix the ✘ items (or re-read the lab), then run verify again."
