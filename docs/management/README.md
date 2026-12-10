# Management

Day-2 operations for the Cloud-Native Stack.

## Index

1. [Scaling](#scaling)
2. [Configuration Changes](#configuration-changes)
3. [Access Control](#access-control)
4. [Incident Response](#incident-response)

---

## Scaling

### Add a worker node

1. Prepare the OS: `ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --limit worker-new --vault-password-file /workspace/.vault_pass`
2. Add `worker-new` to `inventory.yml` under `workers`
3. Run the join playbook: `ansible-playbook -i inventory.yml ops/ansible/join-node.yml --limit worker-new --vault-password-file /workspace/.vault_pass`
4. Verify: `kubectl get nodes | grep worker-new`

### Scale workloads

```bash
kubectl scale deployment my-app --replicas=5
kubectl autoscale deployment my-app --min=3 --max=10 --cpu-percent=70
```

### Drain a node (maintenance)

```bash
kubectl drain node-name --ignore-daemonsets --delete-emptydir-data
kubectl uncordon node-name
```

---

## Configuration Changes

### Update cluster-wide settings

Edit `ops/ansible/vars/main.yml`, then re-run the relevant playbook:

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass
```

### Update kubelet settings

```bash
kubectl patch daemonset kube-proxy -n kube-system --patch '{"spec":{"template":{"spec":{"containers":[{"name":"kube-proxy","args":["--feature-gates=SomeFeature=true"]}]}}}}'
```

### ConfigMap / Secret changes

```bash
kubectl apply -f configmaps/
kubectl rollout restart deployment/my-app
```

---

## Access Control

### Create a service account

```bash
kubectl create serviceaccount ci-deployer -n default
kubectl create token ci-deployer
```

### RBAC roles

```bash
kubectl create role pod-reader --verb=get,list,watch --resource=pods -n default
kubectl create rolebinding pod-reader-binding --role=pod-reader --serviceaccount=default:ci-deployer -n default
```

### SSH access

Target nodes use `os_prep_ssh_user` (from vault). Public keys are distributed by `ops/bootstrap-op-server.sh`.

---

## Incident Response

### Node down

```bash
kubectl get nodes
kubectl describe node <node-name>
kubectl cordon <node-name>
kubectl drain <node-name>
```

### Pod crash loop

```bash
kubectl get pods -A | grep CrashLoop
kubectl logs <pod-name> -n <namespace> --previous
kubectl describe pod <pod-name> -n <namespace>
```

### Etcd unhealthy

```bash
kubectl get componentstatuses
# or check etcd pods directly
kubectl get pods -n kube-system | grep etcd
```

---
