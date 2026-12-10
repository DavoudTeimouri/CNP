# Troubleshooting

Common issues and fixes for the Cloud-Native Stack.

## Index

1. [Cluster Connectivity](#cluster-connectivity)
2. [Pod Scheduling](#pod-scheduling)
3. [Networking](#networking)
4. [Observability Gaps](#observability-gaps)

---

## Cluster Connectivity

### Symptom: `kubectl` cannot reach API server

**Check:**
```bash
kubectl cluster-info
curl -k https://<cp-ip>:6443/healthz
```

**Fix:**
- Verify kubeconfig points to correct API server IP
- Check firewall allows 6443 from client CIDR
- Verify API server pod is running: `kubectl get pods -n kube-system | grep kube-apiserver`

### Symptom: Node NotReady

**Check:**
```bash
kubectl get nodes
kubectl describe node <node>
journalctl -u kubelet -f
```

**Fix:**
- Restart kubelet: `systemctl restart kubelet`
- Verify container runtime (containerd/docker) is running
- Check disk space: `df -h`

---

## Pod Scheduling

### Symptom: Pod stuck in Pending

**Check:**
```bash
kubectl describe pod <pod-name>
kubectl get events --sort-by=.metadata.creationTimestamp
```

**Common causes:**
- Insufficient CPU/memory on nodes
- Node selector / affinity mismatch
- Taint/toleration mismatch
- PersistentVolumeClaim not bound

**Fix:**
- Add nodes or scale down other workloads
- Fix pod spec labels/tolerations
- Provision the requested storage class

---

## Networking

### Symptom: Pod cannot reach service

**Check:**
```bash
kubectl get svc -n <ns>
kubectl get endpoints <svc-name> -n <ns>
kubectl exec <pod> -- curl <svc-ip>:<port>
```

**Fix:**
- Verify kube-proxy daemonset is running
- Check CNI plugin status: `kubectl get daemonset -n kube-system | grep calico` (or flannel/cilium)
- Verify pod CIDR routes exist on nodes

### Symptom: DNS resolution fails

**Check:**
```bash
kubectl exec <pod> -- nslookup kubernetes.default
kubectl get pods -n kube-system | grep coredns
```

**Fix:**
- Restart CoreDNS: `kubectl rollout restart deployment/coredns -n kube-system`
- Verify upstream DNS in `/etc/resolv.conf` on nodes

---

## Observability Gaps

### Symptom: No metrics in Prometheus

**Check:**
```bash
kubectl get servicemonitors -A
kubectl get podmonitors -A
kubectl get pods -n monitoring | grep prometheus
```

**Fix:**
- Deploy Prometheus Operator / kube-prometheus-stack
- Add ServiceMonitor annotations to services
- Verify scrape targets: `http://<prometheus>:9090/targets`

### Symptom: No logs

**Check:**
```bash
kubectl logs <pod-name> -n <ns>
kubectl get daemonset -n kube-system | grep fluentd
```

**Fix:**
- Deploy EFK / Loki stack
- Verify node has container runtime log access
- Check log rotation settings

---
