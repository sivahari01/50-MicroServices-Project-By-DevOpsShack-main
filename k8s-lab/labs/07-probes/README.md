# Lab 07 — Probes ⏱ 30 min

**Idea in 3 lines.** The kubelet asks your container three questions:
- **readiness** — "can you take traffic now?" No → removed from the Service, **not** restarted.
- **liveness** — "are you stuck?" No → container **restarted**.
- **startup** — "have you finished starting?" Until yes, liveness/readiness are paused (for slow apps such as JVMs).

```bash
cd $LAB/labs/07-probes
k apply -f probes.yaml
k get pods -l app=probe -w        # wait for 3/3 READY 1/1, then Ctrl+C
```

## Do it

**1. Readiness: take one pod out of traffic**
```bash
POD=$(k get pod -l app=probe -o name | head -1)
k get endpointslices -l kubernetes.io/service-name=probe -o jsonpath='{.items[0].endpoints[*].addresses}'; echo
k exec $POD -- rm /usr/share/nginx/html/ready
sleep 6
k get pods -l app=probe           # that pod: READY 0/1, RESTARTS 0
k get endpointslices -l kubernetes.io/service-name=probe -o jsonpath='{.items[0].endpoints[*].conditions.ready}'; echo
```
Expected: one endpoint `false`. The pod is alive but gets no traffic. Bring it back:
```bash
k exec $POD -- touch /usr/share/nginx/html/ready
```

**2. Liveness: a "hung" app gets restarted**
```bash
k exec $POD -- rm /usr/share/nginx/html/alive
k get pods -l app=probe -w        # after ~10 s RESTARTS goes to 1; Ctrl+C
k describe $POD | grep -A3 -i "liveness probe failed"
```

**3. Startup probe: the slow-starting app**
`slow-bad.yaml` takes 30 s to start but its liveness probe gives up after ~15 s:
```bash
k apply -f slow-bad.yaml
k get pods -l app=slow-bad -w     # Running → restarted → restarted… → CrashLoopBackOff. Ctrl+C
```
`slow-good.yaml` is the same app with a **startupProbe** that allows up to 60 s:
```bash
k apply -f slow-good.yaml
k get pods -l app=slow-good -w    # becomes 1/1 after ~30 s and stays. Ctrl+C
```

## Break it
Point readiness at a path that never exists:
```bash
k patch deploy probe --type=json -p='[{"op":"replace","path":"/spec/template/spec/containers/0/readinessProbe/httpGet/path","value":"/nope"}]'
k get pods -l app=probe           # the new pod never becomes Ready; the rollout waits
k rollout status deploy/probe --timeout=20s
k rollout undo deploy/probe
```
A bad readiness probe blocks a release instead of breaking production — that is the safety net working.

## Verify
```bash
verify 07
```

## Say it in an interview
> "Readiness controls traffic, liveness controls restarts, startup protects slow starters. A common outage is a liveness probe that is too aggressive — under load the app answers slowly, the kubelet kills it, the other pods get more load and fail too. I keep liveness cheap and lenient, readiness strict, and use a startupProbe for JVM services."

## Clean up
```bash
k delete -f probes.yaml -f slow-bad.yaml -f slow-good.yaml
```
