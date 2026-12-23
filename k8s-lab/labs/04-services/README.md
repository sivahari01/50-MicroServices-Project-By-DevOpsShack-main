# Lab 04 — Services ⏱ 40 min

**Idea in 3 lines.** Pods come and go and change IP. A **Service** gives a stable name + IP and load-balances to all *Ready* pods that match its label selector. Types: **ClusterIP** (inside the cluster), **NodePort** (a port on every node), **LoadBalancer** (cloud LB — on EKS this creates an AWS load balancer).

```
client ─► Service "web" (10.96.x.x, DNS web.default.svc.cluster.local)
               │ selector app=web
               ├─► pod 10.244.1.4:80
               ├─► pod 10.244.2.7:80
               └─► pod 10.244.2.8:80      (the list = EndpointSlice)
```

```bash
cd $LAB/labs/04-services
k apply -f ../03-deployments/deployment.yaml     # the web deployment from lab 03
```

## Do it

**1. ClusterIP service**
```bash
k apply -f web-clusterip.yaml
k get svc web
k get endpointslices -l kubernetes.io/service-name=web
```
Expected: 3 pod IPs in the endpoints.

**2. Call it from inside the cluster** (a throw-away pod)
```bash
k run tmp --rm -it --image=busybox:1.36 --restart=Never -- sh
  wget -qO- http://web | head -4                       # short name (same namespace)
  wget -qO- http://web.default.svc.cluster.local | head -4
  nslookup web
  exit
```

**3. See load balancing** — give every pod a different page:
```bash
for p in $(k get pods -l app=web -o name); do
  k exec $p -- sh -c 'echo "served by $(hostname)" > /usr/share/nginx/html/index.html'
done
k run tmp --rm -it --image=busybox:1.36 --restart=Never -- sh -c 'for i in $(seq 1 9); do wget -qO- http://web; done'
```
Expected: different pod names — requests are spread across pods.

**4. NodePort — reach it from your browser**
```bash
k apply -f web-nodeport.yaml
k get svc web-nodeport          # 80:30080/TCP
curl -s localhost:8080
```
Codespaces → **Ports** tab → port **8080** → open in browser. (kind publishes node port 30080 as 8080.)

**5. A second service for httpd**
```bash
k apply -f httpd.yaml
k run tmp --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- http://httpd
```
Expected: `<html><body><h1>It works!</h1></body></html>`

**6. Quick expose (imperative)**
```bash
k expose deploy web --name=web2 --port=8080 --target-port=80
k get svc web2          # port 8080 on the service → 80 in the pod
k delete svc web2
```

## Break it — the classic "503 after deploy"
```bash
k patch svc web -p '{"spec":{"selector":{"app":"web-v2"}}}'
k get endpointslices -l kubernetes.io/service-name=web     # no endpoints!
k run tmp --rm -it --image=busybox:1.36 --restart=Never -- wget -T 3 -qO- http://web
```
Expected: the call fails/times out. The pods are fine — the selector matches nothing. Fix:
```bash
k apply -f web-clusterip.yaml
k get endpointslices -l kubernetes.io/service-name=web
```

## Verify
```bash
verify 04
```

## Say it in an interview
> "A Service gives pods a stable virtual IP and DNS name and load-balances to the Ready pods matching its selector — the EndpointSlice is the live list. ClusterIP for service-to-service, NodePort or LoadBalancer to expose outside; on EKS a LoadBalancer Service creates an AWS NLB. If I get connection refused or 503 after a deploy, I check endpoints first: empty endpoints means a selector or readiness problem, not capacity."

## Clean up
Keep `web` and `web` service for the next labs. `k delete -f httpd.yaml -f web-nodeport.yaml`
