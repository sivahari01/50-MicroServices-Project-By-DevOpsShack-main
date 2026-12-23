# K8s hands-on lab — from a Pod to a real-time deployment

A practice space that runs entirely in **GitHub Codespaces**: a real 3-node Kubernetes cluster (kind) with `kubectl`, `helm` and `k9s` already installed. You use only small public images (`nginx`, `httpd`, `busybox`), so everything is fast and nothing touches AWS or your laptop.

**Goal:** be able to deploy, expose, configure, update, scale and debug an application on Kubernetes end to end — and explain each step in an interview.

---

## 1. Open your practice space (once, ~5 minutes)

1. Open the repository on GitHub → branch **`k8s-lab`**.
2. **Code** → **Codespaces** → **⋯** → **New with options…**
3. Choose:
   - Branch: `k8s-lab`
   - Dev container configuration: **K8s hands-on lab**
   - Machine type: **2-core** (enough, and uses the least free quota)
4. **Create codespace**. The first start takes 3–5 minutes: tools are installed, then the cluster is created automatically.
5. In the terminal, check:

```bash
kubectl get nodes
```

You should see three nodes `Ready`: `lab-control-plane`, `lab-worker`, `lab-worker2`.

> **If `kubectl get nodes` says `connection to the server localhost:8080 was refused`** — there is no cluster yet. Usually the Codespace was created with the repo's *default* configuration instead of **K8s hands-on lab**. Fix it with one command (2–3 minutes), then open a new terminal:
> ```bash
> bash k8s-lab/setup/install-tools.sh     # installs kind/k9s + shortcuts, then creates the cluster
> ```
> After a Codespace restart, if nodes are missing: `cluster up`.

**Shortcuts installed for you**

| Type | Does |
|---|---|
| `k` | `kubectl` (with tab completion) |
| `cluster up / down / reset / status` | create, delete or rebuild the practice cluster |
| `verify 03` | checks your work for lab 03 and prints PASS/FAIL |
| `$do` | `--dry-run=client -o yaml` → generate YAML: `k create deploy web --image=nginx $do > web.yaml` |
| `k9s` | terminal dashboard (optional) |

**Save your free hours:** Codespaces gives free core-hours each month. When you finish a session: GitHub → *Your codespaces* → **Stop**. Your files and the cluster survive a stop; `cluster up` restarts it.

---

## 2. The path (about 8–10 hours in total)

Do the labs in order. Each one is 20–45 minutes: **Do it → Break it → Verify → Say it**.

| # | Lab | You will be able to | Time |
|---|---|---|---|
| 01 | [Pods](labs/01-pods/README.md) | run, inspect, exec into, log and delete pods; multi-container pod | 30 m |
| 02 | [Namespaces & labels](labs/02-namespaces-labels/README.md) | organise and select resources | 20 m |
| 03 | [Deployments](labs/03-deployments/README.md) | self-healing, scaling, ReplicaSets | 30 m |
| 04 | [Services](labs/04-services/README.md) | ClusterIP, NodePort, DNS, endpoints | 40 m |
| 05 | [ConfigMaps & Secrets](labs/05-config-secrets/README.md) | inject config and files without rebuilding images | 30 m |
| 06 | [Rolling update & rollback](labs/06-rolling-updates/README.md) | zero-downtime release, bad release, undo | 40 m |
| 07 | [Probes](labs/07-probes/README.md) | readiness vs liveness vs startup | 30 m |
| 08 | [Resources & limits](labs/08-resources/README.md) | requests, limits, OOMKilled, Pending | 35 m |
| 09 | [Ingress](labs/09-ingress/README.md) | one entry point, path & host routing for nginx + httpd | 40 m |
| 10 | [Autoscaling (HPA)](labs/10-autoscaling/README.md) | metrics-server, HPA under real load | 40 m |
| 11 | [Storage](labs/11-storage/README.md) | PVC, data that survives pod restarts | 25 m |
| 12 | [Troubleshooting drill](labs/12-troubleshooting/README.md) | fix 6 broken deployments like on-call | 45 m |
| 13 | [Capstone: real-time deployment](labs/13-capstone/README.md) | dev → prod release with Helm, zero downtime proven | 60 m |

Fast track (one long day): 01 → 03 → 04 → 05 → 06 → 07 → 08 → 12 → 13.

Keep [CHEATSHEET.md](CHEATSHEET.md) open in a side tab.

---

## 3. How a real deployment flows (what the labs build up to)

```
 git push ─► CI builds image ─► registry ─► kubectl/helm apply ─► API server ─► etcd (desired state)
                                                                     │
                              scheduler picks a node ◄───────────────┘
                                         │
                     kubelet on node pulls image, starts container, runs probes
                                         │
     Deployment ► ReplicaSet ► Pods ◄─ Service (stable IP + DNS) ◄─ Ingress ◄─ users
                                ▲
                       HPA adds/removes pods from CPU metrics
```

Every lab touches one box of this picture. Lab 13 runs the whole thing.

---

## 4. Rules that save time

- **Type the commands**, don't paste them all — you remember what your fingers did.
- Read the **Expected** line before running a command; compare after.
- When something fails: `k get` → `k describe` → `k logs` → `k get events`. In that order. Every time.
- Start each lab clean: every lab ends with a clean-up line. Or run `cluster reset` (1–2 min).
- If you are stuck for more than 10 minutes, open the lab's **Solution** section.

---

*Practice material for learning. Images are public Docker Hub images; nothing here deploys to AWS or production.*
