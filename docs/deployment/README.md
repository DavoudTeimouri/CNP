# Deployment

Deployment procedures for the Cloud-Native Stack.

## Index

1. [Prerequisites](#prerequisites)
2. [Infrastructure Provisioning](#infrastructure-provisioning)
3. [Cluster Bootstrap](#cluster-bootstrap)
4. [Application Deployment](#application-deployment)

---

## Prerequisites

Complete these before deploying any cluster.

### Operation server ready

Run `ops/bootstrap-op-server.sh` on a fresh VM (see `docs/deployment/operation-server.md`).

```bash
sudo bash ops/bootstrap-op-server.sh
sudo -iu ops
cd /workspace/ansible
```

### Target nodes reachable

- SSH from `ops` user to every target node using ed25519 key
- `ansible-playbook -i inventory.yml all -m ping` succeeds

### OS prepared on every target node

Run the OS preparation playbook on all targets before deploying anything:

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
```

This sets chrony, disables SELinux (RHEL), turns off swap, hardens SSH, installs base packages and kernel parameters.

---

## Infrastructure Provisioning

Provision the VMs/bare-metal that will form the cluster.

### Hardware sizing

| Node type | CPU | RAM | Disk | Count |
|---|---|---|---|---|
| Control plane | 4+ vCPU | 8+ GB | 100+ GB SSD | 1, 3 or 5 |
| Worker | 4+ vCPU | 16+ GB | 100+ GB SSD | 2+ |
| Etcd (if separate) | 2+ vCPU | 4+ GB | 50+ GB SSD | 3 or 5 |

### Networking

- Static IP or DHCP reservation per node
- DNS names: `cp-01.example.com`, `worker-01.example.com`, etc.
- Pod CIDR: `10.244.0.0/16` (adjustable in `vars/main.yml`)
- Service CIDR: `10.96.0.0/12` (adjustable in `vars/main.yml`)
- Firewall: allow SSH (22), HTTPS (6443), VXLAN (8472), etcd (2379-2380)

### Add targets to inventory

Edit `inventory.yml`:

```yaml
all:
  children:
    control_plane:
      hosts:
        cp-01:
          ansible_host: 10.0.0.10
    workers:
      hosts:
        worker-01:
          ansible_host: 10.0.0.20
        worker-02:
          ansible_host: 10.0.0.21
```

---

## Cluster Bootstrap

Bootstrap Kubernetes on prepared nodes.

### Run the bootstrap playbook

Create `ops/ansible/bootstrap-cluster.yml` (stub below) then run:

```bash
ansible-playbook -i inventory.yml ops/ansible/bootstrap-cluster.yml \
  --vault-password-file /workspace/.vault_pass
```

### Verify

```bash
kubectl get nodes
kubectl get pods -A
```

All nodes should show `Ready`.

---

## Application Deployment

Deploy workloads on the bootstrapped cluster.

### Deploy via manifest

```bash
kubectl apply -f manifests/
```

### Deploy via Helm

```bash
helm repo add stable https://charts.helm.sh/stable
helm install my-app stable/my-app
```

### Verify

```bash
kubectl get pods,svc,ingress -A
```

---
