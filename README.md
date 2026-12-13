# Cloud-Native Stack Guide

Step-by-step guide for Cloud-Native Stack deployment, management, maintenance, and troubleshooting.

## Prerequisites

- Operation server: Ubuntu 22.04/24.04 or RHEL 8/9 / Rocky / Alma / Oracle Linux
- Target nodes: same distro family as operation server
- Network connectivity between operation server and all target nodes
- Root/sudo access on all nodes
- Internet access on operation server (for initial bootstrap); target nodes can be offline

## How to Use This Repository

### Download or Clone

```bash
# Option A: Clone via SSH (recommended)
git clone git@github.com:DavoudTeimouri/CNP.git
cd CNP

# Option B: Download as ZIP from GitHub UI, unzip, then:
cd CNP
```

Set repository root for subsequent commands:

```bash
export REPO_ROOT=$(pwd)
```

### Step 0: Prepare the Operation Server

The operation server is the control node that runs all Ansible playbooks.

Hardware minimum (per node role):

| Role | vCPU | RAM | Disk |
|------|------|-----|------|
| Operation server | 2 | 4 GB | 100 GB |
| K8s control plane | 2 | 4 GB | 100 GB |
| K8s worker | 2 | 4 GB | 100 GB |
| Registry | 4 | 8 GB | 200 GB |
| Ceph | 4 | 8 GB | 500 GB per OSD device |
| Load balancer | 2 | 2 GB | 50 GB |

Provision a VM matching `docs/deployment/operation-server.md`, then:

```bash
# SSH into the VM as root or an admin user with sudo

# Run the bootstrap shell script (installs Python, Ansible, creates 'ops' user, sets up vault)
sudo -S -p '' bash ops/bootstrap-op-server.sh

# Replace the generated vault password with your own
echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass
chown ops:ops /workspace/.vault_pass

# Configure target nodes to use Squid proxy (port 3128)
export http_proxy=http://$(hostname -I | awk '{print $1}'):3128
export https_proxy=http://$(hostname -I | awk '{print $1}'):3128

# Distribute ops SSH public key to all target nodes:
sudo -S -p '' -u ops cat /home/ops/.ssh/id_ed25519.pub
# Add this key to ~/.ssh/authorized_keys on each target node:
#   ssh-copy-id -i /home/ops/.ssh/id_ed25519.pub user@<target-host>

# Switch to ops user and run OS preparation:
sudo -S -p '' -iu ops
cd $REPO_ROOT/ops/ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass
```

### Create inventory.yml

Before running any playbook, create `inventory.yml` at repo root with your target hosts:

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
    registry:
      hosts:
        registry-server:
          ansible_host: 10.0.0.30
    load_balancer:
      hosts:
        lb-01:
          ansible_host: 10.0.0.70
        lb-02:
          ansible_host: 10.0.0.71
```

See `docs/deployment/inventory.md` for full variable reference per group.

### Bootstrap secrets vault

```bash
cd $REPO_ROOT/ops/ansible
ansible-vault create group_vars/all/vault.yml --vault-password-file /workspace/.vault_pass
```

Add at minimum:

```yaml
log_elk_password: <your-elk-password>
lb_keepalived_auth_pass: <your-keepalived-auth>
```

Never commit `vault.yml` or `/workspace/.vault_pass`.

### Step 1: Deploy Registry Manager (Nexus + Harbor)

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-registry.yml --vault-password-file /workspace/.vault_pass
```

### Step 2: Bootstrap Kubernetes Control Plane

```bash
ansible-playbook -i inventory.yml ops/ansible/bootstrap-cluster.yml --vault-password-file /workspace/.vault_pass
```

### Step 3: Join Worker Nodes

```bash
ansible-playbook -i inventory.yml ops/ansible/join-node.yml --vault-password-file /workspace/.vault_pass
```

### Step 4: Deploy Ceph Storage

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-ceph.yml --vault-password-file /workspace/.vault_pass
```

### Step 5: Deploy Load Balancer

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-lb.yml --vault-password-file /workspace/.vault_pass
```

### Step 6: (Optional) Deploy Centralized Logging with Filebeat

Filebeat ships host + container logs to a central aggregator. Enable only when using ELK / Seq / Splunk as your log server; skip if using Loki/Promtail or if logging is opt-in (`log_server_type: "none"`).

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-filebeat.yml --vault-password-file /workspace/.vault_pass
```

### Step 7: Verify Deployment

```bash
kubectl get nodes -o wide
kubectl get pods -A
ceph -s
curl -k https://${REGISTRY_HOST:-registry.example.com}
curl -k https://${NEXUS_HOST:-nexus.example.com}
```

## Configuration Reference

All variables are defined in `ops/ansible/vars/main.yml` and can be overridden via `-e` or inventory.

### Key Variable Categories

| Category | Variables |
|---|---|
| Time/chrony | `os_prep_time_manage`, `os_prep_time_servers` |
| Services | `os_prep_services_disable` |
| SELinux | `os_prep_selinux_disable` |
| Swap | `os_prep_swap_off`, `os_prep_swap_mounts` |
| Packages | `os_prep_base_packages` |
| Sysctl | `os_prep_sysctl` |
| SSH | `os_prep_ssh_harden`, `os_prep_ssh_root_login`, `os_prep_ssh_password_auth` |
| Logging | `os_prep_log_level`, `os_prep_fail_fast`, `log_server_type`, `log_forwarder` |
| Load Balancer | `lb_version`, `lb_vip`, `lb_vrrp_interface`, backend hosts/ports |
| Registry | `registry_data_root`, `nexus_version`, `harbor_version` |
| Ceph | `ceph_version`, `ceph_role`, `ceph_osd_devices` |
| Filebeat | `fb_conf_dir`, `fb_log_dir`, `fb_config_overwrite` |
| Overwrite prompts | `fb_config_overwrite`, `lb_config_overwrite`, `registry_config_overwrite`, `os_prep_config_overwrite` |

### Mandatory Logging / Error Handling

All playbooks follow a unified framework (`lib/ansible/logging.yml`, `lib/ansible/task-wrapper.yml`, `lib/sh/logging.sh`):

1. **Every task registers its result**
2. **Every task sets `failed_when: false`** (failures handled explicitly)
3. **Every task has a debug log** for its result when log level allows
4. **Fail fast** controlled by `os_prep_fail_fast` var
5. **Config overwrite prompts** — playbooks check existing configs and ask before overwriting (`*_config_overwrite` vars default to `prompt`)

### Log Levels

| Level | Description |
|-------|-------------|
| `debug` | Verbose, includes task details and stack traces |
| `info` | Normal operations (default) |
| `warning` | Only warnings and errors |
| `error` | Only errors |

### Running with Debug

```bash
# Ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e ansible_log_level=debug \
  --vault-password-file /workspace/.vault_pass

# Shell
DEBUG=true ops/bootstrap-op-server.sh
```

## Offline / Air-Gapped Environments

This stack is designed for offline deployment. The operation server runs a Squid caching proxy (port 3128) configured by `bootstrap-op-server.sh`. All target nodes should use this proxy for package/container downloads.

```bash
export http_proxy=http://<ops-server-ip>:3128
export https_proxy=http://<ops-server-ip>:3128
```

## Credentials & Security

- All secrets stored in `group_vars/all/vault.yml` encrypted via `ansible-vault`
- Vault password file at `/workspace/.vault_pass` (chmod 600, never committed)
- SSH keys for ops user distributed to target nodes

## Documentation

| Doc | Description |
|---|---|
| `docs/deployment/operation-server.md` | Operation server requirements, bootstrap |
| `docs/deployment/registry-manager.md` | Nexus + Harbor deployment, backup/restore |
| `docs/deployment/logging.md` | Centralized logging (ELK/Seq/Splunk/Fluentd) |
| `docs/deployment/load-balancer.md` | Nginx + Keepalived + HAProxy setup |
| `docs/management/README.md` | Day-2 operations (scaling, updates, certificates) |
| `docs/maintenance/README.md` | Upgrades, patches, backups, DR |
| `docs/troubleshooting/README.md` | Common issues and fixes |

## Quick Reference Commands

```bash
# OS prep
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass

# Registry
ansible-playbook -i inventory.yml ops/ansible/deploy-registry.yml --vault-password-file /workspace/.vault_pass

# K8s control plane
ansible-playbook -i inventory.yml ops/ansible/bootstrap-cluster.yml --vault-password-file /workspace/.vault_pass

# Worker nodes
ansible-playbook -i inventory.yml ops/ansible/join-node.yml --vault-password-file /workspace/.vault_pass

# Ceph
ansible-playbook -i inventory.yml ops/ansible/deploy-ceph.yml --vault-password-file /workspace/.vault_pass

# Load balancer
ansible-playbook -i inventory.yml ops/ansible/deploy-lb.yml --vault-password-file /workspace/.vault_pass

# Filebeat (optional logging)
ansible-playbook -i inventory.yml ops/ansible/deploy-filebeat.yml --vault-password-file /workspace/.vault_pass
```

## Prerequisites

- Operation server: Ubuntu 22.04/24.04 or RHEL 8/9 / Rocky / Alma / Oracle Linux
- Target nodes: same distro family as operation server
- Network connectivity between operation server and all target nodes
- Root/sudo access on all nodes
- Internet access on operation server (for initial bootstrap); target nodes can be offline

## Support

See `docs/troubleshooting/README.md` for common issues. Open an issue on GitHub for bugs or feature requests.
Last updated: 2025-12-11
