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

## Directory layout (created by `op-server-prep.yml`)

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

# 4. Run operation server preparation
ansible-playbook -i inventory.yml ops/ansible/op-server-prep.yml --vault-password-file /workspace/.vault_pass

# 5. Switch to ops user
sudo -iu ops
cd /workspace/ansible

# 6. Run OS preparation on all target nodes
ansible-playbook -i ../inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass

# 7. Proceed to Cloud-Native Stack deployment docs
```

## What `op-server-prep.yml` does

1. Installs Python 3 + pip
2. Installs Ansible via pip (latest stable)
3. Installs Ansible Galaxy collections (`community.general`)
4. Creates `ops` user with passwordless sudo (`wheel` on RHEL, `sudo` on Debian)
5. Hardens sudoers (`/etc/sudoers.d/ops`, validated with `visudo`)
6. Creates `/workspace` directory structure owned by `ops`
7. Installs CLI tools (`git`, `vim`, `tmux`, `htop`, `curl`, `wget`, `jq`, `yq`, `bash-completion`)
8. Configures git for `ops` user
9. Deploys ops SSH public key from vault (`ops_ssh_public_key`)
10. Sets `/workspace/.vault_pass` to mode `0600`

## Variables

All settings live in `ops/ansible/vars/main.yml`. Add to vault:

- `ops_ssh_public_key` — ed25519 public key distributed to targets
- `os_prep_ssh_user` — ssh user for target nodes
- `os_prep_ssh_key_path` — private key path on operation server
