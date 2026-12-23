# Lab 13 — Capstone: a real-time deployment, end to end ⏱ 60 min

You now run a release the way a real team does: one **Helm chart**, two environments (**dev**, **prod**), a release with **proof of zero downtime**, a config change, a failed release that **rolls itself back**, and autoscaling under load.

```
                       Helm chart "shop" (same for every environment)
                                     │
         values-dev.yaml ────────────┼──────────── values-prod.yaml
         1 replica, blue              │              3 replicas, green, HPA, PDB
                ▼                     │                     ▼
  namespace shop-dev                  │         namespace shop-prod
  Host: shop-dev.local                │         Host: shop.local
                                      ▼
  Traefik ingress ─► shop-web (nginx) ── /api/ ──► shop-api (httpd)
```

Needs: Traefik from lab 09 and metrics-server from lab 08.
```bash
cd $LAB/labs/13-capstone
k get pods -n traefik && k top nodes
```

## Step 1 — Review before you deploy (what a reviewer checks in a pull request)
```bash
helm lint chart/shop
helm template shop chart/shop -f values-prod.yaml | less      # the exact YAML that will be applied
helm template shop chart/shop -f values-prod.yaml | grep -E "kind:|replicas:|image:"
```
Find in the output: the probes, `maxUnavailable: 0`, the `checksum/config` annotation, resources, the HPA and the PodDisruptionBudget.

## Step 2 — Deploy to dev and smoke-test
```bash
helm upgrade --install shop chart/shop -n shop-dev --create-namespace -f values-dev.yaml --wait
k get all,ingress -n shop-dev
curl -s -H "Host: shop-dev.local" localhost:8081/version.txt     # 1.0.0
curl -s -H "Host: shop-dev.local" localhost:8081/api/            # {"service":"api",...,"env":"dev"}
```
See the page in your browser: `k port-forward -n shop-dev svc/shop-web 8090:80` → open port 8090.

## Step 3 — Promote the same chart to prod
```bash
helm upgrade --install shop chart/shop -n shop-prod --create-namespace -f values-prod.yaml --wait
k get deploy,hpa,pdb -n shop-prod
curl -s -H "Host: shop.local" localhost:8081/api/                 # env: prod
helm list -A
```
Same chart, different values — no copy-pasted YAML per environment.

## Step 4 — Release v2 to prod with zero downtime (the main event)
Terminal 1 — the "users":
```bash
bash zero-downtime-check.sh shop.local 90
```
Terminal 2 — the release (new nginx version + new app version):
```bash
helm upgrade shop chart/shop -n shop-prod -f values-prod.yaml \
  --set version=2.0.0 --set web.tag=1.27 --wait --timeout 3m
k get rs -n shop-prod
```
Expected in terminal 1 at the end: `failed: 0`, versions `1.0.0` and `2.0.0` both answered, **✅ zero downtime**.
What made it zero-downtime: readiness probes + `maxUnavailable: 0` + `preStop: sleep 5` + enough replicas.

## Step 5 — A config-only change still rolls out
```bash
helm upgrade shop chart/shop -n shop-prod -f values-prod.yaml --set version=2.0.0 --set web.tag=1.27 --set color="#c2417a" --wait
k get pods -n shop-prod -l component=web       # new pod names: the checksum annotation changed
```

## Step 6 — A bad release that rolls itself back
```bash
helm upgrade shop chart/shop -n shop-prod -f values-prod.yaml \
  --set version=3.0.0 --set web.tag=1.27-typo --atomic --timeout 60s
```
Expected after ~60 s: `release failed … rolled back`. Check:
```bash
helm history shop -n shop-prod                  # revision 4 failed, a new revision restores revision 3
curl -s -H "Host: shop.local" localhost:8081/version.txt     # still 2.0.0
```
`--atomic` = "if the release isn't healthy in time, undo it". Without it, use `helm rollback shop <revision> -n shop-prod`.

## Step 7 — Autoscaling in prod
```bash
k run load -n shop-prod --image=busybox:1.36 --restart=Never -- \
  sh -c 'while true; do wget -qO- http://shop-web/ >/dev/null; wget -qO- http://shop-web/api/ >/dev/null; done'
k get hpa -n shop-prod -w        # watch CPU and REPLICAS rise (1–3 min); Ctrl+C
k delete pod load -n shop-prod
```
nginx is very efficient, so CPU may climb slowly. To see it scale faster: `k patch hpa shop-web -n shop-prod -p '{"spec":{"metrics":[{"type":"Resource","resource":{"name":"cpu","target":{"type":"Utilization","averageUtilization":10}}}]}}'`.

## Step 8 — Disruption: drain a node like during an upgrade
```bash
k get pods -n shop-prod -o wide -l component=web
k drain lab-worker --ignore-daemonsets --delete-emptydir-data     # PDB keeps ≥ 2 web pods running
k get pods -n shop-prod -o wide -l component=web                   # all moved to lab-worker2
k uncordon lab-worker
```

## Release checklist (use it at work)
| Before | During | After |
|---|---|---|
| `helm lint`, `helm template` reviewed | watch `rollout status` / `helm --wait` | smoke test: `/version.txt`, `/api/` |
| image tag exists in the registry | watch error rate & latency dashboards | `helm history` recorded |
| probes, resources, PDB present | keep a load/curl check running | compare latency with the previous version |
| rollback command ready | stop if errors rise: `helm rollback` | update the change ticket |

## How this maps to a real company
- **CI** builds and pushes the image (tag = git SHA), runs `helm lint` and `helm template` + a policy check.
- **CD** runs the same `helm upgrade --install --atomic` against dev, then prod after approval — or Argo CD syncs the chart from Git.
- **EKS** differences: `ingress.className: alb` (AWS Load Balancer Controller), StorageClass `gp3`, image from ECR, Karpenter for nodes.
- See `ci-example.yml` for a GitHub Actions pipeline that spins up kind, deploys this chart and runs the smoke test (copy it to `.github/workflows/` to enable it).

## Verify
```bash
verify 13
```

## Say it in an interview (2-minute story)
> "Our services ship as one Helm chart with per-environment values. CI builds the image and lints/renders the chart; CD runs `helm upgrade --atomic`, so an unhealthy release rolls back by itself. Zero downtime comes from readiness probes, maxUnavailable 0, a preStop delay so the load balancer stops sending traffic before the pod exits, and a PodDisruptionBudget for node drains. Config changes roll out through a checksum annotation. During releases we watch error rate and P95, and the HPA handles peaks. As a performance engineer I run a load test during a release to prove there's no latency spike or error burst."

## Clean up
```bash
helm uninstall shop -n shop-dev; helm uninstall shop -n shop-prod
k delete ns shop-dev shop-prod
```
