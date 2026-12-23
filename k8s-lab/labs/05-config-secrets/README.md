# Lab 05 — ConfigMaps & Secrets ⏱ 30 min

**Idea in 3 lines.** Same image, different settings per environment. A **ConfigMap** holds plain config (env vars or whole files); a **Secret** holds passwords/tokens (base64-encoded — *not* encrypted by default). Both are injected into pods as environment variables or mounted files.

```bash
cd $LAB/labs/05-config-secrets
```

## Do it

**1. Create config and a secret**
```bash
k apply -f configmap.yaml
k create secret generic db-cred --from-literal=DB_USER=shop --from-literal=DB_PASSWORD='S3cret!'
k get cm,secret
k get secret db-cred -o jsonpath='{.data.DB_PASSWORD}' | base64 -d; echo
```
That last line shows why base64 is **not** security — anyone who can read the Secret can decode it.

**2. Use them in a deployment**
```bash
cat site.yaml          # look for envFrom, env.valueFrom.secretKeyRef, volumeMounts
k apply -f site.yaml
k rollout status deploy/site
```

**3. Check what the pod received**
```bash
POD=$(k get pod -l app=site -o name | head -1)
k exec $POD -- env | grep -E 'APP_|DB_'
k exec $POD -- cat /usr/share/nginx/html/index.html
k port-forward deploy/site 8090:80     # open in browser, Ctrl+C to stop
```

**4. Change config without rebuilding the image**
```bash
k edit cm site-content         # change the <h1> text, save, exit
sleep 60; k exec $POD -- cat /usr/share/nginx/html/index.html
```
Mounted **files** update by themselves (within about a minute).

```bash
k patch cm app-config -p '{"data":{"APP_COLOR":"green"}}'
k exec $POD -- env | grep APP_COLOR     # still the old value!
k rollout restart deploy/site
k rollout status deploy/site
k exec $(k get pod -l app=site -o name | head -1) -- env | grep APP_COLOR
```
**Environment variables** only change when the pod restarts. In real deployments teams add a checksum of the ConfigMap to the pod template (Helm does this) so a config change triggers a rollout.

## Break it
```bash
k patch deploy site --type=json -p='[{"op":"add","path":"/spec/template/spec/containers/0/envFrom/-","value":{"configMapRef":{"name":"does-not-exist"}}}]'
k get pods -l app=site            # new pod: CreateContainerConfigError (old pods keep serving)
k describe pod $(k get pods -l app=site --sort-by=.metadata.creationTimestamp -o name | tail -1) | tail -5
k rollout undo deploy/site        # back to the working version
```

## Verify
```bash
verify 05
```

## Say it in an interview
> "I keep the image the same across environments and inject differences through ConfigMaps and Secrets — as env vars or mounted files. Mounted files refresh automatically; env vars need a restart, so we hash the config into the pod template to trigger a rollout. Secrets are only base64, so in production we enable encryption at rest and usually sync them from AWS Secrets Manager with External Secrets."

## Clean up
```bash
k delete -f site.yaml -f configmap.yaml; k delete secret db-cred
```
