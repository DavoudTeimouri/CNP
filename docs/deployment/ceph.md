# Ceph Storage Cluster Deployment (cephadm binaries)

This document describes how to deploy a Ceph storage cluster from the
operation server using **Ansible + cephadm binaries** (not Docker Compose),
with the Nginx reverse proxy on the registry server as the upstream for OS
updates and container image pulls.

## Architecture

```
Operation Server (Ansible control node)
    |
    | ansible-playbook (SSH)
    v
Ceph Nodes (mon, mgr, osd)
    |
    | cephadm binaries -> reverse proxy (port 3128)
    v
Nginx Reverse Proxy (registry server, port 3128)
    |
    | upstream
    v
Repository/Registry Manager Server (Nexus + Harbor)
```

The reverse proxy serves as a single egress point:

- OS package updates (apt/dnf via proxy)
- Container image pulls (`ceph/ceph` via registry mirror)
- Ceph node provisioning via cephadm

Ceph nodes communicate with the registry server through the reverse proxy,
so no Ceph node needs direct internet access.

## Inventory

Multiple nodes and roles are supported via the `ceph` inventory group.
Each host defines its `ceph_role` (`mon`, `mgr`, `osd`) and optional
`ceph_osd_devices` for OSD nodes.

```yaml
# inventory.yml
all:
  children:
    ceph:
      hosts:
        ceph-mon-01:
          ansible_host: 10.0.0.40
          ceph_role: mon
        ceph-mon-02:
          ansible_host: 10.0.0.41
          ceph_role: mon
        ceph-mon-03:
          ansible_host: 10.0.0.42
          ceph_role: mon
        ceph-mgr-01:
          ansible_host: 10.0.0.50
          ceph_role: mgr
        ceph-osd-01:
          ansible_host: 10.0.0.60
          ceph_role: osd
          ceph_osd_devices: /dev/vdb,/dev/vdc
        ceph-osd-02:
          ansible_host: 10.0.0.61
          ceph_role: osd
          ceph_osd_devices: /dev/vdb
```

Add/remove hosts and roles freely — the playbook loops over the `ceph`
group and derives the role per host.

## Variables

Defined in `ops/ansible/vars/main.yml`:

| Variable | Default | Meaning |
|----------|---------|---------|
| `ceph_version` | `18.2.0` | Ceph container image version |
| `ceph_image` | `ceph/ceph:v18.2.0` | Ceph container image |
| `ceph_container_engine` | `docker` | `docker` or `podman` |
| `ceph_dashboard_port` | `8443` | Ceph dashboard HTTPS port |
| `ceph_mon_port` | `6789` | Monitor port |
| `ceph_public_network` | `10.0.0.0/24` | Ceph public network |
| `ceph_cluster_network` | `10.0.0.0/24` | Ceph cluster network |
| `ceph_data_dir` | `/var/lib/ceph` | Ceph data directory |
| `ceph_conf_dir` | `/etc/ceph` | Ceph config directory |
| `ceph_rbd_pool` | `rbd` | RBD pool name |

## Container engine

cephadm manages containers via `docker` or `podman` (set via
`ceph_container_engine`). The engine is configured to pull images through
the reverse proxy:

- **Docker**: `/etc/docker/daemon.json` with `registry-mirrors`
- **Podman**: `/etc/containers/registries.conf` with a mirror entry

## Bootstrap prerequisites (operation server)

The operation server bootstrap (`ops/bootstrap-op-server.sh`) installs
`cephadm` and `ceph-common` on all distros so cephadm is available to
provision Ceph nodes:

| Distro | Packages added |
|--------|---------------|
| Ubuntu/Debian | `cephadm ceph-common` |
| RHEL/Rocky/Alma/CentOS/Fedora | `cephadm ceph-common` |

## Deployment

Run from the operation server:

```bash
sudo -iu ops
cd /workspace/ansible

# Deploy Ceph cluster (cephadm binaries)
ansible-playbook -i inventory.yml ops/ansible/deploy-ceph.yml \
  --vault-password-file /workspace/.vault_pass \
  -e "ceph_container_engine=docker"

# Or with podman
ansible-playbook -i inventory.yml ops/ansible/deploy-ceph.yml \
  --vault-password-file /workspace/.vault_pass \
  -e "ceph_container_engine=podman"
```

## Reverse proxy as OS/image source

The reverse proxy (Nginx on the registry server, port 3128) connects to the
repository/registry manager server. Ceph nodes route OS updates and image
pulls through it:

1. **OS updates**: apt/dnf proxy settings point to `http://registry.example.com:3128`
2. **Image pulls**: container engine registry mirror points to the proxy
3. **Ceph images**: `ceph/ceph:v18.2.0` pulled via proxy from Harbor/Nexus

The reverse proxy itself must be deployed first (see
`docs/deployment/reverse-proxy.md`) on the registry server alongside
Nexus + Harbor.

## Verify

```bash
# From any Ceph node
ceph health
ceph osd tree
ceph status

# Dashboard
https://<ceph-mgr-node>:8443
```

## Offline environment

See `docs/deployment/offline-deployment.md` for the full offline workflow.
Stage Ceph container images on an internet-connected host, push to the local
Harbor/Nexus registry, then Ceph nodes pull through the reverse proxy — no
Ceph node needs direct internet access.
