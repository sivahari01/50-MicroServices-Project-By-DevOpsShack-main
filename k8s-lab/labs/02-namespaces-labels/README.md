# Lab 02 — Namespaces & labels ⏱ 20 min

**Idea in 3 lines.** A **namespace** is a folder for resources (dev, prod, team-a) with its own names, quotas and permissions. A **label** is a key=value tag; **selectors** find resources by label. Services, Deployments and HPAs all find their pods through labels — a wrong label is one of the most common real outages.

```bash
cd $LAB/labs/02-namespaces-labels
```

## Do it

**1. Create two environments**
```bash
k create namespace dev
k apply -f prod-namespace.yaml
k get ns
```

**2. Same pod name in both — no clash**
```bash
k run web --image=nginx:1.27 -n dev -l app=web,env=dev
k run web --image=nginx:1.27 -n prod -l app=web,env=prod
k get pods -A -l app=web          # -A = all namespaces
```

**3. Work in a namespace without typing `-n` every time**
```bash
k config set-context --current --namespace=dev
k get pods                        # shows dev's web
k config set-context --current --namespace=default
```

**4. Select by labels**
```bash
k run api  --image=httpd:2.4 -n dev -l app=api,env=dev,tier=backend
k get pods -n dev --show-labels
k get pods -n dev -l tier=backend
k get pods -n dev -l 'app in (web,api)'
k get pods -n dev -L app,tier      # show labels as columns
```

**5. Change labels on a running pod**
```bash
k label pod web -n dev version=v1
k label pod web -n dev env=qa --overwrite
k label pod web -n dev version-    # remove a label
k get pod web -n dev --show-labels
```

**6. Put a limit on a namespace** (how platform teams protect a shared cluster)
```bash
k apply -f dev-quota.yaml
k describe quota -n dev
```
Note: pods created *before* the quota (`web`, `api`) keep running; the quota checks new pods only.

## Break it
The quota requires every pod in `dev` to declare CPU/memory requests and limits:
```bash
k run nolimits --image=nginx:1.27 -n dev
```
Expected: `Error from server (Forbidden): ... must specify limits.cpu ...`. Fix:
```bash
k run withlimits --image=nginx:1.27 -n dev --overrides='{"spec":{"containers":[{"name":"withlimits","image":"nginx:1.27","resources":{"requests":{"cpu":"50m","memory":"32Mi"},"limits":{"cpu":"100m","memory":"64Mi"}}}]}}'
k describe quota -n dev
```

## Verify
```bash
verify 02
```

## Say it in an interview
> "Namespaces separate environments or teams and carry quotas and RBAC. Labels are how Kubernetes wires things together — a Service or Deployment selects pods by labels, so after a deploy with 503s, I check the Service selector against the pod labels first."

## Clean up
```bash
k delete ns dev prod
```
