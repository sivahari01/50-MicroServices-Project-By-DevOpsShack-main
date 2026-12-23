# Lab 08 — Requests, limits, OOMKilled, Pending ⏱ 35 min

**Idea in 3 lines.** **Requests** = what the scheduler reserves for the pod on a node (and what HPA % is measured against). **Limits** = hard caps. Over the **CPU** limit → throttled (slow, not killed). Over the **memory** limit → **OOMKilled** (exit 137, restart).

Units: CPU `1` = 1 core = `1000m`; memory `Mi`/`Gi` (1Gi = 1024Mi). Never write memory as `512m` — that means 0.512 bytes.

```bash
cd $LAB/labs/08-resources
```

## Do it

**1. Install metrics-server** (gives you `kubectl top`; kind needs the insecure-TLS flag)
```bash
k apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
k patch deploy metrics-server -n kube-system --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
k rollout status deploy/metrics-server -n kube-system
sleep 45; k top nodes
```

**2. A well-sized pod**
```bash
k apply -f sized.yaml
k describe pod sized | grep -A6 -E "Limits|Requests"
k get pod sized -o jsonpath='{.status.qosClass}{"\n"}'      # Burstable
k describe node lab-worker | grep -A10 "Allocated resources"
```

**3. CPU throttling — slow, not killed**
```bash
k apply -f cpu-hog.yaml           # wants a full core, limit is 200m
sleep 60; k top pod cpu-hog       # stays at ~200m — capped
k get pod cpu-hog                 # Running, 0 restarts
```

**4. Memory over the limit — OOMKilled**
```bash
k apply -f mem-hog.yaml           # allocates 250 MiB, limit 128Mi
k get pod mem-hog -w              # OOMKilled → CrashLoopBackOff. Ctrl+C
k describe pod mem-hog | grep -A5 "Last State"    # Reason: OOMKilled, Exit Code: 137
```
Fix it: edit `mem-hog.yaml`, set the memory limit to `300Mi`, then `k delete -f mem-hog.yaml && k apply -f mem-hog.yaml`. It now runs.

**5. Asking for more than any node has — Pending**
```bash
k apply -f too-big.yaml           # requests 50 CPUs
k get pod too-big                 # Pending forever
k describe pod too-big | tail -4  # 0/3 nodes are available: Insufficient cpu
```

**6. Defaults for pods that forget to set resources**
```bash
k apply -f limitrange.yaml
k run nodefaults --image=nginx:1.27
k get pod nodefaults -o jsonpath='{.spec.containers[0].resources}{"\n"}'   # filled in by the LimitRange
```

## Break it
Give `sized` a CPU limit *lower* than its request:
```bash
k delete pod sized
sed 's/cpu: 500m/cpu: 50m/' sized.yaml | k apply -f -
```
Expected: rejected — `must be less than or equal to cpu limit`. Validation happens at the API server, before scheduling.

## Verify
```bash
verify 08
```

## Say it in an interview
> "Requests drive scheduling and HPA, limits are caps. CPU is compressible — over the limit you're throttled, which shows as latency while the pod looks healthy. Memory isn't — over the limit the container is OOMKilled with exit 137. Requests higher than any node can fit give Pending pods. I size requests from observed P95 usage under load and set memory request = limit for JVMs."

## Clean up
```bash
k delete -f sized.yaml -f cpu-hog.yaml -f mem-hog.yaml -f too-big.yaml -f limitrange.yaml --ignore-not-found
k delete pod nodefaults --ignore-not-found
```
(Keep metrics-server — lab 10 needs it.)
