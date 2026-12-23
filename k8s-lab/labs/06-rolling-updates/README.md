# Lab 06 — Rolling update & rollback ⏱ 40 min

**Idea in 3 lines.** Changing a Deployment's pod template (image, env, config) starts a **rollout**: a new ReplicaSet scales up while the old one scales down, a few pods at a time. With readiness probes and enough replicas, users see **zero downtime**. A bad release is reverted with `rollout undo`.

```
maxSurge: 1, maxUnavailable: 0, replicas: 4
 old RS: 4 ─ 4 ─ 3 ─ 3 ─ 2 ─ 2 ─ 1 ─ 1 ─ 0
 new RS: 0 ─ 1 ─ 1 ─ 2 ─ 2 ─ 3 ─ 3 ─ 4 ─ 4     (always ≥ 4 pods serving)
```

```bash
cd $LAB/labs/06-rolling-updates
k apply -f app.yaml
k rollout status deploy/shop
```

## Do it

**1. Start a "user" that calls the app every 0.3 s** (keep this terminal open)
```bash
k run user --image=busybox:1.36 --restart=Never -- sh -c \
  'while true; do wget -qO- -T 2 http://shop/version.txt 2>/dev/null || echo "FAILED"; sleep 0.3; done'
k logs -f user
```
Expected: `v1` repeating.

**2. Release v2** (second terminal)
```bash
k apply -f app-v2.yaml          # new image tag + new version text
k rollout status deploy/shop
k get rs -l app=shop             # old RS scaled to 0, new RS at 4
```
In the first terminal: `v1` lines switch to `v2` lines — and **no `FAILED`**. That is a zero-downtime release.

**3. History**
```bash
k rollout history deploy/shop
k rollout history deploy/shop --revision=2
```
The `CHANGE-CAUSE` column comes from the `kubernetes.io/change-cause` annotation in the YAML.

**4. Release a bad version**
```bash
k apply -f app-v3-bad.yaml       # image tag that does not exist
k rollout status deploy/shop --timeout=40s    # times out
k get pods -l app=shop           # 1 new pod ImagePullBackOff, 4 old pods still Running
```
Users still get `v2` (check terminal 1): `maxUnavailable: 0` kept the old pods. This is why those two settings matter.

**5. Roll back**
```bash
k rollout undo deploy/shop
k rollout status deploy/shop
k rollout history deploy/shop
```
To go to a specific revision: `k rollout undo deploy/shop --to-revision=1`

**6. Pause a rollout (canary-style check)**
```bash
k rollout pause deploy/shop
k set image deploy/shop nginx=nginx:1.27-alpine
k get pods -l app=shop            # nothing changes while paused
k rollout resume deploy/shop
k rollout status deploy/shop
```

## Break it — what if maxUnavailable is high?
```bash
k patch deploy shop -p '{"spec":{"strategy":{"rollingUpdate":{"maxSurge":0,"maxUnavailable":3}}}}'
k get pods -l app=shop -w &          # watch in the background
k set image deploy/shop nginx=nginx:1.26
```
Three of the four pods terminate at once: for a few seconds only **one** pod serves all traffic. With a real load that means a latency spike or errors in the middle of a release. Stop the watch (`kill %1`) and restore the safe settings: `k apply -f app-v2.yaml`.

## Verify
```bash
verify 06
```

## Say it in an interview
> "A rolling update creates a new ReplicaSet and shifts pods across in steps controlled by maxSurge and maxUnavailable. With maxUnavailable 0 and a readiness probe, capacity never drops and a broken image just gets stuck on one pod while the old version keeps serving. I watch `rollout status`, and if the release is bad I `rollout undo`. In a performance test I always check that latency doesn't spike during a rollout."

## Clean up
```bash
k delete pod user; k delete -f app.yaml
```
