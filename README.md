# Cloud-Native Stack Guide

Step-by-step guide for Cloud-Native Stack deployment.

## Prerequisites

- Operation server: Ubuntu 22.04/24.04 or RHEL 8/9 / Rocky / Alma / Oracle Linux
- Root access on operation server via `sudo su -` (no extra user created)
- Reachable repositories on operation server — checked by bootstrap preflight before installing; Internet/default repos unless `PKG_SOURCE=internal` preset (see Package Source)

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
# SSH into the VM, then switch to root (no extra user is created)
sudo su -

# Run bootstrap (installs Python, Ansible, sets up vault)
bash ops/bootstrap-op-server.sh  # checks required repos first, stops if unavailable

# Replace the generated vault password with your own
echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass

# Run OS preparation (still as root):
cd $REPO_ROOT/ops/ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass
```

### Inventory

Create `inventory.yml` at repo root with your target hosts:

```yaml
---
all:
  children:
    operation_server:
      hosts:
        op-server:
          ansible_host: 127.0.0.1
          ansible_connection: local
    # target servers — add as you prepare them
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

Bootstrap shows required repositories (OS apt/dnf, PyPI, GitHub when clone needed) and checks them **before** installing anything; if any required repo is unreachable it stops and installs nothing. Default = Internet/default repositories. Preset an internal OS mirror without prompting:

```bash
PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/
```

Container runtime, reverse proxy, Galaxy collections, and Git configuration are **not** in bootstrap — separate playbooks later. Details: `docs/deployment/operation-server.md`.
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