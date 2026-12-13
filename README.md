# Cloud-Native Stack Guide

Step-by-step guide for Cloud-Native Stack deployment.

## Prerequisites

- Operation server: Ubuntu 22.04/24.04 or RHEL 8/9 / Rocky / Alma / Oracle Linux
- Root/sudo access on operation server
- Internet access on operation server (packages from default apt/dnf repositories)

## How to Use This Repository

### Download or Clone

```bash
# Option A: Clone via SSH (recommended)
git clone git@github.com:DavoudTeimouri/CNP.git
cd CNP

# Option B: Download as ZIP from GitHub UI, unzip, then:
cd CNP
```

Set repository root:

```bash
export REPO_ROOT=$(pwd)
```

### Step 0: Prepare the Operation Server

The operation server is the control node. It runs Ansible playbooks for all target servers.

Hardware minimum:

| Role | vCPU | RAM | Disk |
|------|------|-----|------|
| Operation server | 2 | 4 GB | 100 GB |

Provision a VM matching `docs/deployment/operation-server.md`, then:

```bash
# SSH into the VM as root or an admin user with sudo

# Run the bootstrap shell script (installs Python, Ansible, creates 'ops' user, sets up vault)
sudo -S -p '' bash ops/bootstrap-op-server.sh

# Replace the generated vault password with your own
echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass
chown ops:ops /workspace/.vault_pass

# Switch to ops user and run OS preparation:
sudo -iu ops
cd $REPO_ROOT/ops/ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass
```

### Inventory

Create `inventory.yml` at repo root with your target hosts:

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
```

### Vault

Credentials stored in `group_vars/all/vault.yml` encrypted via ansible-vault. Vault password at `/workspace/.vault_pass` (chmod 600, never committed).

## Configuration

All variables in `ops/ansible/vars/main.yml`. Override via `-e` or inventory.

| Variable | Default | Description |
|----------|---------|-------------|
| `os_prep_log_level` | info | debug, info, warn, error |
| `os_prep_fail_fast` | false | stop on first task failure |
| `os_prep_config_overwrite` | prompt | prompt/yes/no for config files |
| `os_prep_time_manage` | true | manage chrony time sync |
| `os_prep_swap_off` | true | disable swap |
| `os_prep_ssh_harden` | true | disable root login & password auth |

## Mandatory Logging & Error Handling

All playbooks follow unified framework:

1. Every task registers its result
2. Every task sets `failed_when: false`
3. Every task has a debug log
4. Fail fast controlled by `os_prep_fail_fast`
5. Config overwrite prompts ask before overwriting existing files

## Package Source

Packages installed from default OS repositories (apt/dnf). Set `http_proxy`/`https_proxy` if behind a firewall.

## Next Steps (after Operation Server ready)

Use operation server to prepare target nodes by role:

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_role=worker \
  -e os_prep_new_host_setup=true \
  --vault-password-file /workspace/.vault_pass
```

## Support

See `docs/troubleshooting/README.md` for common issues. Open an issue on GitHub for bugs or feature requests.
Last updated: 2025-12-13