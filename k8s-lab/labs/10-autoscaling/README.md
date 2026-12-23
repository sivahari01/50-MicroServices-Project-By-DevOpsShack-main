# Lab 10 — Autoscaling with HPA ⏱ 40 min

**Idea in 3 lines.** The **Horizontal Pod Autoscaler** checks metrics (every 15 s) and changes `replicas`:
`desired = ceil(current × currentCPU% / targetCPU%)` — where CPU% is measured **against the request**.
No requests → no CPU % → HPA can't work. Scaling up is fast; scaling down waits 5 minutes by default.

```bash
cd $LAB/labs/10-autoscaling
k top nodes || echo "Install metrics-server first: lab 08, step 1"
```

## Do it

**1. Deploy a CPU-heavy demo app** (official Kubernetes example image: every request burns CPU)
```bash
k apply -f php-apache.yaml
k rollout status deploy/php-apache
```

**2. Create the HPA**
```bash
cat hpa.yaml          # min 1, max 8, target 50% CPU, scale-down after 60 s (lab speed)
k apply -f hpa.yaml
k get hpa php-apache
```
Expected after ~30 s: `TARGETS cpu: 0%/50%`, `REPLICAS 1`. (`<unknown>` for the first seconds is normal.)

**3. Generate load** (terminal 2)
```bash
k run load --image=busybox:1.36 --restart=Never -- sh -c "while true; do wget -q -O- http://php-apache; done"
```

**4. Watch it scale** (terminal 1)
```bash
k get hpa php-apache -w
```
Expected over 1–3 minutes: CPU climbs well above 50%, `REPLICAS` goes 1 → 4 → 6…, and CPU per pod falls back toward the target. In another tab: `k get pods -l app=php-apache -w` and `k top pods`.

**5. Stop the load and watch it scale down**
```bash
k delete pod load
k get hpa php-apache -w          # replicas drop after the 60 s stabilisation window
```

**6. Read the HPA's decisions**
```bash
k describe hpa php-apache | tail -15     # "New size: 5; reason: cpu resource utilization above target"
```

## Break it
Remove the resources block (no CPU request) and see the HPA go blind. (Removing only the request is not enough: if a limit is set, Kubernetes copies it into the request.)
```bash
k patch deploy php-apache --type=json -p='[{"op":"remove","path":"/spec/template/spec/containers/0/resources"}]'
sleep 40; k get hpa php-apache                 # cpu: <unknown>/50%
k describe hpa php-apache | grep -i "missing request"
k apply -f php-apache.yaml                     # fix
```
Then make the max too low: `k patch hpa php-apache -p '{"spec":{"maxReplicas":2}}'`, start the load again — HPA is stuck at 2 with CPU far above target (`ScalingLimited` in describe). That's the "maxReplicas too low" incident.

## Verify
```bash
verify 10
```

## Say it in an interview
> "HPA scales replicas from metrics — CPU utilisation relative to the request, or custom metrics like RPS or queue lag. It reacts after load arrives: metrics lag plus pod start-up time, so for known peaks we raise minReplicas in advance. If pods can't be placed, they go Pending and the cluster autoscaler or Karpenter adds nodes. In load tests I always check HPA events alongside latency."

## Clean up
```bash
k delete -f hpa.yaml -f php-apache.yaml; k delete pod load --ignore-not-found
```
