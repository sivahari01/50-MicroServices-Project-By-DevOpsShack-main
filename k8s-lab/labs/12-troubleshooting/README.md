# Lab 12 — Troubleshooting drill ⏱ 45 min

You are on call. Six apps in namespace `drill` are broken. Find and fix each one **using only kubectl**. Don't open the YAML files until you have a diagnosis — that's the skill.

```bash
cd $LAB/labs/12-troubleshooting
bash break.sh           # deploys the six broken apps
k get all -n drill
```

## The method — every time, in this order
```
1. k get pods -n drill                     → STATUS and RESTARTS tell you the category
2. k describe pod <pod> -n drill           → read Events at the bottom
3. k logs <pod> -n drill [--previous]      → what the app said (previous = before the crash)
4. k get svc,endpointslices -n drill       → is traffic reaching the pods?
5. k get events -n drill --sort-by=.lastTimestamp
```

| You see | Usually means |
|---|---|
| `ImagePullBackOff` / `ErrImagePull` | wrong image name/tag, private registry, no network |
| `CrashLoopBackOff` | app starts and exits — read `logs --previous` |
| `CreateContainerConfigError` | missing ConfigMap / Secret / key |
| `Pending` | no node fits (requests), PVC not bound, taints |
| `Running` but `0/1` READY | readiness probe failing |
| `Running`, but calls fail | Service selector / port / targetPort wrong |

## The six tickets

| # | Ticket | Test that must pass when fixed |
|---|---|---|
| 1 | "**app1** never starts" | `k get deploy app1 -n drill` → 2/2 |
| 2 | "**app2** keeps restarting" | `k get deploy app2 -n drill` → 1/1, restarts stop |
| 3 | "**app3** pods are Running but the service returns nothing" | `bash check.sh 3` |
| 4 | "**app4** connection refused" | `bash check.sh 4` |
| 5 | "**app5** stuck creating" | `k get deploy app5 -n drill` → 1/1 |
| 6 | "**app6** never gets a node" | `k get deploy app6 -n drill` → 1/1 |

Fix with `k edit`, `k set image`, `k patch`, or `k create` — like you would at 3 a.m.

```bash
bash check.sh           # checks all six
verify 12               # same check, for your progress
```

<details>
<summary>Hints (open only if stuck 10 minutes on one ticket)</summary>

1. `describe` → Events: look at the image name very carefully.
2. `logs --previous` → the command line is wrong.
3. `k get endpointslices -n drill` → compare `k get svc app3 -o yaml` selector with `k get pods --show-labels`.
4. Endpoints exist, but… what port does httpd listen on, and what is `targetPort`?
5. `describe` → Events mention a ConfigMap.
6. `describe` → `Insufficient memory`. How much did it ask for?
</details>

<details>
<summary>Solutions</summary>

```bash
k set image deploy/app1 -n drill nginx=nginx:1.27
k patch deploy app2 -n drill --type=json -p='[{"op":"replace","path":"/spec/template/spec/containers/0/command","value":["httpd-foreground"]}]'
k patch svc app3 -n drill -p '{"spec":{"selector":{"app":"app3"}}}'
k patch svc app4 -n drill --type=json -p='[{"op":"replace","path":"/spec/ports/0/targetPort","value":80}]'
k create configmap app5-config -n drill --from-literal=MODE=prod
k patch deploy app6 -n drill --type=json -p='[{"op":"replace","path":"/spec/template/spec/containers/0/resources/requests/memory","value":"64Mi"}]'
```
</details>

## Say it in an interview
> "I start from the pod status, because it tells me the category: image pull, crash, config, scheduling or readiness. Then describe for events, logs with `--previous` for crashes, and endpoints for traffic problems. Connection refused usually means a wrong targetPort or empty endpoints; a timeout usually means network policy, security groups or an overloaded target."

## Clean up
```bash
k delete ns drill
```
