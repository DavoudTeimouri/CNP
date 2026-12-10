# Maintenance

Upgrades, patches and backups for the Cloud-Native Stack.

## Index

1. [Cluster Upgrades](#cluster-upgrades)
2. [Component Patches](#component-patches)
3. [Backup and Restore](#backup-and-restore)
4. [Certificate Rotation](#certificate-rotation)

---

## Cluster Upgrades

### Upgrade Kubernetes version

1. Drain control plane nodes one at a time
2. Upgrade kubelet/kubeadm on control plane
3. Upgrade etcd
4. Upgrade worker nodes one at a time
5. Uncordon and verify

```bash
kubectl drain <node> --ignore-daemonsets
# run upgrade commands
kubectl uncordon <node>
kubectl get nodes
```

### Upgrade CNI / CSI

```bash
kubectl apply -f manifests/cni/
kubectl rollout status daemonset/calico-node -n kube-system
```

---

## Component Patches

### OS package updates

```bash
ansible-playbook -i inventory.yml -m package -a "name='*' state=latest" all --vault-password-file /workspace/.vault_pass
# Reboot if kernel updated
ansible-playbook -i inventory.yml -m reboot all --vault-password-file /workspace/.vault_pass
```

### Container image updates

```bash
kubectl set image deployment/my-app my-app=registry.example.com/my-app:v2
kubectl rollout status deployment/my-app
```

---

## Backup and Restore

### Etcd backup

```bash
ETCDCTL_API=3 etcdctl snapshot save /workspace/backups/etcd-snapshot-$(date +%F).db \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key
```

### Persistent volume backup

Use Velero or cloud snapshots:

```bash
velero backup create cluster-backup --include-namespaces default,kube-system
```

### Restore

```bash
ETCDCTL_API=3 etcdctl snapshot restore /workspace/backups/etcd-snapshot.db
velero restore create --from-backup cluster-backup
```

---

## Certificate Rotation

### Rotate Kubernetes certificates

```bash
kubeadm certs renew all
systemctl restart kubelet
```

### Rotate etcd certificates

```bash
kubeadm certs renew etcd-ca
systemctl restart etcd
```

### Verify expiry

```bash
kubeadm certs check-expiration
```

---
