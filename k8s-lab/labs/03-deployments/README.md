# Lab 03 — Deployments ⏱ 30 min

**Idea in 3 lines.** A **Deployment** says "I want 3 copies of this pod, always". It creates a **ReplicaSet**, which creates the **Pods** and replaces any that die. This is how every real application runs.

```
Deployment (web)  ──►  ReplicaSet (web-7d4b9c)  ──►  Pod web-7d4b9c-aaaa
   desired: 3              keeps count = 3            Pod web-7d4b9c-bbbb
   strategy, template                                 Pod web-7d4b9c-cccc
```

```bash
cd $LAB/labs/03-deployments
```

## Do it

**1. Create it**
```bash
cat deployment.yaml          # read: replicas, selector, template.labels (must match!)
k apply -f deployment.yaml
k get deploy,rs,pods -l app=web -o wide
```
Expected: `web 3/3`, one ReplicaSet, three pods spread over `lab-worker` and `lab-worker2`.

**2. Self-healing** — open a second terminal and watch:
```bash
k get pods -l app=web -w
```
In the first terminal delete a pod:
```bash
k delete pod $(k get pods -l app=web -o name | head -1)
```
Watch: one pod `Terminating`, a new one `ContainerCreating` → `Running` within seconds. Ctrl+C the watch.

**3. Scale**
```bash
k scale deploy web --replicas=6
k get pods -l app=web -o wide
k scale deploy web --replicas=2
```

**4. Scale the "real" way** — edit `deployment.yaml`, set `replicas: 4`, then
```bash
k apply -f deployment.yaml
k get deploy web
```
> In real teams the YAML in Git is the truth. `k scale` is fine for testing, but the next `apply` from Git will set it back.

**5. See who owns what**
```bash
k get pod $(k get pods -l app=web -o name | head -1 | cut -d/ -f2) -o jsonpath='{.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}{"\n"}'
```
Pod → owned by ReplicaSet → owned by Deployment.

**6. A second app: Apache httpd**
```bash
k create deployment httpd --image=httpd:2.4 --replicas=2 $do > httpd-deploy.yaml
k apply -f httpd-deploy.yaml
k get deploy
```

## Break it
Delete the ReplicaSet (not the deployment):
```bash
k delete rs -l app=web
k get rs,pods -l app=web
```
The Deployment immediately creates a new ReplicaSet and pods. Now delete the Deployment itself:
```bash
k delete deploy web
k get pods -l app=web       # all gone — nothing above it to recreate them
```
Re-apply for the verify step: `k apply -f deployment.yaml`

## Verify
```bash
verify 03
```

## Say it in an interview
> "A Deployment manages ReplicaSets, which keep the desired number of pods running. If a pod or node dies, the ReplicaSet controller notices the count is wrong and creates a replacement. The Deployment's job is rollouts: a new template means a new ReplicaSet, scaled up while the old one scales down."

## Clean up
Keep `web` for lab 04. Remove httpd: `k delete -f httpd-deploy.yaml`
