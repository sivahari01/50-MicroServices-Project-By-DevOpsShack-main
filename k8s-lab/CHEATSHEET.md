# kubectl cheat sheet (the 20% you use 80% of the time)

`k` = `kubectl`. Add `-n <ns>` for a namespace, `-A` for all namespaces.

## Look
```bash
k get pods -o wide                     # IP, node
k get deploy,rs,pods,svc -l app=web    # everything for one app
k get pods --show-labels
k get events --sort-by=.lastTimestamp | tail -20
k describe pod <pod>                   # Events at the bottom = the answer, most of the time
k logs <pod> [-c container] [-f] [--previous] [--tail=50]
k logs deploy/web                      # logs of one pod of the deployment
k top nodes; k top pods                # needs metrics-server
k get pod <pod> -o yaml | less
k explain deployment.spec.strategy     # built-in docs for any field
```

## Create / change
```bash
k apply -f file.yaml                   # create or update (declarative — use this)
k delete -f file.yaml
k create deploy web --image=nginx:1.27 --replicas=3 $do > web.yaml   # generate YAML
k expose deploy web --port=80 --target-port=80 $do > svc.yaml
k run tmp --rm -it --image=busybox:1.36 --restart=Never -- sh        # throw-away debug pod
k exec -it <pod> -- sh
k port-forward svc/web 8090:80
k edit deploy web
k set image deploy/web nginx=nginx:1.27
k scale deploy web --replicas=5
k label pod <pod> env=dev --overwrite
```

## Release
```bash
k rollout status deploy/web
k rollout history deploy/web
k rollout undo deploy/web [--to-revision=N]
k rollout restart deploy/web           # restart pods (e.g. after a Secret change)
k rollout pause / resume deploy/web
```

## Helm
```bash
helm upgrade --install <rel> <chart> -n <ns> --create-namespace -f values.yaml --wait --atomic
helm list -A
helm history <rel> -n <ns>
helm rollback <rel> <revision> -n <ns>
helm template <rel> <chart> -f values.yaml     # render without installing
helm uninstall <rel> -n <ns>
```

## Status → meaning → first command
| Status | Meaning | Do |
|---|---|---|
| `Pending` | no node fits / PVC unbound | `describe pod` → Events |
| `ImagePullBackOff` | image name/tag/registry | `describe pod` |
| `CrashLoopBackOff` | app exits on start | `logs --previous` |
| `CreateContainerConfigError` | missing ConfigMap/Secret | `describe pod` |
| `OOMKilled` (exit 137) | memory limit hit | raise limit or fix leak |
| `Running 0/1` | readiness failing | `describe pod`, check probe path/port |
| Running but 503/refused | service selector/targetPort | `get endpointslices`, `get svc -o yaml` |
| `Evicted` | node out of memory/disk | `describe node` → pressure |

## Units
CPU: `1` = `1000m` = 1 core · Memory: `Mi`, `Gi` (1Gi = 1024Mi) — never `512m` for memory.

## Cluster
```bash
cluster up | down | reset | status      # this lab's helper
k get nodes -o wide
k describe node lab-worker | grep -A8 "Allocated resources"
k drain lab-worker --ignore-daemonsets --delete-emptydir-data ; k uncordon lab-worker
```
