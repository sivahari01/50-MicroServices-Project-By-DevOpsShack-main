# Lab 11 — Storage: volumes, PVCs, StatefulSets ⏱ 25 min

**Idea in 3 lines.** A container's filesystem disappears when the container is replaced. `emptyDir` lives as long as the **pod**. A **PersistentVolumeClaim (PVC)** asks for a disk that outlives pods; a **StorageClass** creates it on demand (kind: local-path; EKS: EBS gp3).

```bash
cd $LAB/labs/11-storage
k get storageclass          # "standard (default)" — kind's local-path provisioner
```

## Do it

**1. Data written to the container filesystem is lost**
```bash
k run temp --image=httpd:2.4
k exec temp -- sh -c 'echo "<h1>my data</h1>" > /usr/local/apache2/htdocs/index.html'
k delete pod temp && k run temp --image=httpd:2.4 && sleep 5
k exec temp -- cat /usr/local/apache2/htdocs/index.html     # back to "It works!"
k delete pod temp
```

**2. A PVC keeps the data**
```bash
k apply -f pvc.yaml -f site-with-pvc.yaml
k get pvc,pv                        # Bound once the pod is scheduled
POD=$(k get pod -l app=docs -o name)
k exec $POD -- sh -c 'echo "<h1>saved on a PVC at $(date)</h1>" > /usr/local/apache2/htdocs/index.html'
k delete $POD
k rollout status deploy/docs
k exec $(k get pod -l app=docs -o name) -- cat /usr/local/apache2/htdocs/index.html   # still there
```

**3. StatefulSet: stable names, one disk per pod** (how databases and Kafka run)
```bash
k apply -f statefulset.yaml
k get pods -l app=cache -w           # cache-0, then cache-1 — in order. Ctrl+C
k get pvc                            # data-cache-0, data-cache-1
k exec cache-0 -- sh -c 'echo I am cache-0 > /data/id'
k delete pod cache-0                 # comes back with the SAME name and the SAME disk
sleep 10; k exec cache-0 -- cat /data/id
```

## Break it
Ask for a storage class that doesn't exist:
```bash
sed 's/name: docs-data/name: broken-pvc/; s/storageClassName: standard/storageClassName: fast-ssd/' pvc.yaml | k apply -f -
k get pvc broken-pvc                 # Pending forever
k describe pvc broken-pvc | tail -3  # storageclass "fast-ssd" not found
k delete pvc broken-pvc
```

## Verify
```bash
verify 11
```

## Say it in an interview
> "Pods are disposable, so state goes on PersistentVolumes claimed through PVCs and created by a StorageClass — EBS on EKS. Deployments share or don't need disks; StatefulSets give each replica a stable name and its own volume, which is what databases and brokers need. EBS volumes are tied to one availability zone, so a pod can be Pending if its node is in another AZ."

## Clean up
```bash
k delete -f statefulset.yaml -f site-with-pvc.yaml -f pvc.yaml
k delete pvc -l app=cache
```
