# Lab 01 — Pods ⏱ 30 min

**Idea in 3 lines.** A Pod is the smallest thing Kubernetes runs: one or more containers that share an IP address and volumes. You almost never create Pods directly in real life — Deployments do it for you (lab 03). But every debugging session ends up at a Pod, so you must be fast with them.

```bash
cd $LAB/labs/01-pods
```

## Do it

**1. Run a pod the quick way**
```bash
k run web --image=nginx:1.27 --port=80
k get pods -o wide
```
Expected: `web   1/1   Running` and a pod IP like `10.244.1.5`, on `lab-worker` or `lab-worker2`.

**2. Look inside**
```bash
k describe pod web          # read Events at the bottom: Scheduled → Pulling → Pulled → Created → Started
k logs web                  # nginx access/start-up log
k exec -it web -- bash      # a shell inside the container
  cat /etc/nginx/conf.d/default.conf
  curl -s localhost | head -5     # (if curl is missing: exit, it's fine)
  exit
```

**3. Reach it from your browser**
```bash
k port-forward pod/web 8090:80
```
Codespaces shows a pop-up "port 8090 is available" → **Open in browser** → "Welcome to nginx!". Press `Ctrl+C` to stop.

**4. Same pod, the YAML way** (this is how real teams work)
```bash
k delete pod web
cat pod.yaml
k apply -f pod.yaml
k get pod web --show-labels
```

**5. Generate YAML instead of writing it**
```bash
k run httpd --image=httpd:2.4 --port=80 $do > my-httpd.yaml
cat my-httpd.yaml
k apply -f my-httpd.yaml
```

**6. Two containers in one pod** — a sidecar writes the page, nginx serves it
```bash
k apply -f multi-container.yaml
k get pod web-sidecar            # READY 2/2
k exec web-sidecar -c nginx -- cat /usr/share/nginx/html/index.html
k logs web-sidecar -c writer
```
Both containers share the `html` volume (and the same IP — `localhost` works between them).

## Break it
```bash
k run broken --image=nginx:does-not-exist
k get pod broken                 # ErrImagePull → ImagePullBackOff
k describe pod broken | tail -8  # the exact reason is in Events
k delete pod broken
```
Then kill nginx inside the pod and watch the restart count:
```bash
k exec web -- nginx -s stop
k get pod web                    # RESTARTS 1 — the kubelet restarted the container
```

## Verify
```bash
verify 01
```

## Say it in an interview
> "A pod is one or more containers sharing a network namespace and volumes, scheduled together on one node. I rarely create bare pods — a Deployment manages them — but when debugging I go `get` → `describe` for events → `logs` (with `--previous` after a crash) → `exec` inside."

## Clean up
```bash
k delete -f pod.yaml -f my-httpd.yaml -f multi-container.yaml --ignore-not-found
```
