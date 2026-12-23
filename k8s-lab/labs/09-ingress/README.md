# Lab 09 — Ingress ⏱ 40 min

**Idea in 3 lines.** One entry point for many services. An **Ingress** is a set of HTTP routing rules (host and path → Service). An **Ingress controller** (Traefik, NGINX, AWS Load Balancer Controller…) reads those rules and does the routing. Without a controller, an Ingress object does nothing.

```
browser ─► :8081 ─► Traefik (ingress controller) ─┬─ /nginx  ─► Service web   ─► nginx pods
                                                  ├─ /httpd  ─► Service httpd ─► httpd pods
                                                  └─ Host: httpd.local ─► Service httpd
```

> We use **Traefik** here. The community ingress-nginx controller has been retired, and on EKS you would normally use the AWS Load Balancer Controller (it turns an Ingress into an ALB). The Ingress YAML is the same idea everywhere; newer clusters also use the **Gateway API**.

```bash
cd $LAB/labs/09-ingress
k apply -f ../03-deployments/deployment.yaml -f ../04-services/web-clusterip.yaml -f ../04-services/httpd.yaml
```

## Do it

**1. Install the controller with Helm** (NodePort 30081 → port 8081 on the Codespace)
```bash
helm repo add traefik https://traefik.github.io/charts
helm repo update
helm upgrade --install traefik traefik/traefik -n traefik --create-namespace -f traefik-values.yaml
k get pods,svc -n traefik
k get ingressclass
```
Expected: a `traefik` pod Running, service `NodePort … 80:30081`, ingress class `traefik`.

**2. Path-based routing**
```bash
cat ingress-paths.yaml      # /nginx → web, /httpd → httpd, prefix stripped by a Traefik middleware
k apply -f ingress-paths.yaml
k get ingress
curl -s localhost:8081/nginx | grep -i title
curl -s localhost:8081/httpd
```
Expected: `<title>Welcome to nginx!</title>` and `It works!`. In the **Ports** tab open **8081** and add `/nginx` or `/httpd` to the URL.

**3. Host-based routing**
```bash
k apply -f ingress-hosts.yaml
curl -s -H "Host: nginx.local" localhost:8081 | grep -i title
curl -s -H "Host: httpd.local" localhost:8081
curl -s -o /dev/null -w "%{http_code}\n" -H "Host: unknown.local" localhost:8081    # 404
```
(Real DNS would point `nginx.example.com` at the load balancer; `-H Host:` fakes that.)

**4. What the controller sees**
```bash
k describe ingress paths
k logs -n traefik deploy/traefik --tail=20
```

## Break it
Point the `/httpd` rule at a service that doesn't exist:
```bash
k patch ingress paths --type=json -p='[{"op":"replace","path":"/spec/rules/0/http/paths/1/backend/service/name","value":"httpd-typo"}]'
curl -s -o /dev/null -w "%{http_code}\n" localhost:8081/httpd     # 404 or 503
k describe ingress paths | grep -A2 httpd                          # backend shows <error: endpoints … not found>
k apply -f ingress-paths.yaml
```

## Verify
```bash
verify 09
```

## Say it in an interview
> "A Service exposes one app; an Ingress routes HTTP by host and path to many Services through one load balancer, and an ingress controller implements it. On EKS the AWS Load Balancer Controller turns an Ingress into an ALB with target groups pointing at pod IPs. When I get 404/503 at the edge, I check the Ingress rules, then the backend Service and its endpoints."

## Clean up
```bash
k delete -f ingress-paths.yaml -f ingress-hosts.yaml
```
(Keep Traefik installed — lab 13 uses it.)
