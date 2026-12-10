# Prepare Operation Server

The operation server (control node) runs all Ansible playbooks that prepare and manage the Cloud-Native Stack. Everything runs from here; target nodes are managed over SSH.

## Hardware requirements

| Resource | Minimum | Recommended | Notes |
|---|---|---|---|
| CPU | 2 vCPU | 4+ vCPU | Ansible runs, parallel task forks |
| RAM | 4 GB | 8+ GB | Control-node memory + collection caches + fact gathering |
| Disk | 20 GB | 50+ GB | OS + repo clone + playbooks + logs + backups |
| Network | 1 Gbps | 10 Gbps | Low latency to all managed nodes |

## Software requirements

- **OS:** Ubuntu 22.04/24.04 LTS, RHEL 9, Rocky Linux 9, AlmaLinux 9
- **Python:** 3.10+
- **Ansible:** 2.17+ (core), installed via `pip` for latest stable
- **Git:** 2.30+
- **SSH client:** OpenSSH 8+
- **Optional:** podman/docker for container-based tooling

## Network requirements

- Static IP or reserved DHCP lease
- DNS-resolvable hostname
- Outbound internet (Ansible Galaxy, package repos, container images)
- Inbound SSH (port 22) from admin workstation CIDR
- Outbound SSH (port 22) to all target nodes

## Security requirements

- Dedicated `ops` user with passwordless `sudo`
- SSH key pair (ed25519) for `ops` user; public key distributed to all target nodes
- `ansible-vault` password file at `/workspace/.vault_pass` (`chmod 600`), never committed
- Firewall: allow SSH in from admin CIDR, allow outbound to target CIDRs

## Directory layout (created by `ops/bootstrap-op-server.sh`)

```text
/workspace/
├── ansible/             # This repo clone (playbooks, vars, vault)
├── playbooks/           # Additional playbooks
├── inventory/           # Inventory files (static or generated)
└── backups/             # Vault backups, etcd snapshots, etc.
```

## Quick start

```bash
# 1. Provision a VM matching the specs above
# 2. SSH in as root or an admin user with sudo

# 3. Clone this repo onto the operation server
git clone git@github.com:DavoudTeimouri/CNP.git /workspace/ansible
cd /workspace/ansible

# 4. Run operation server preparation (as root / with sudo)
sudo bash ops/bootstrap-op-server.sh

# 5. Switch to ops user
sudo -iu ops
cd /workspace/ansible

# 6. Run OS preparation on all target nodes
ansible-playbook -i ../inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass

# 7. Proceed to Cloud-Native Stack deployment docs
```

## What `ops/bootstrap-op-server.sh` does

1. Detects OS (Ubuntu/Debian or RHEL/Rocky/Alma/CentOS/Fedora)
2. Installs base packages (`python3`, `pip`, `git`, `vim`, `tmux`, `htop`, `curl`, `wget`, `jq`, `yq`, `bash-completion`, `sudo`)
3. Installs Ansible via pip (`ansible-core>=2.17`, `ansible>=10`)
4. Installs Ansible Galaxy collection `community.general`
5. Creates `ops` user with passwordless sudo (`wheel` on RHEL, `sudo` on Debian)
6. Hardens sudoers (`/etc/sudoers.d/ops`, validated with `visudo`)
7. Creates `/workspace` directory structure owned by `ops`
8. Configures git for `ops` user
9. Generates ed25519 SSH key for `ops` user (if missing)
10. Creates `/workspace/.vault_pass` (`chmod 600`, owned by ops)
11. Hardens SSH (`PermitRootLogin no`, `PasswordAuthentication no`, reloads sshd)
12. Clones this repo into `/workspace/ansible`

## Variables

All settings live in `ops/ansible/vars/main.yml`. Add to vault:

- `os_prep_ssh_user` — ssh user for target nodes
- `os_prep_ssh_key_path` — private key path on operation server
