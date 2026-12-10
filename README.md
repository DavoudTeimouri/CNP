# Cloud-Native Stack Guide

Step-by-step guide for Cloud-Native Stack deployment, management, maintenance and troubleshooting.

## Structure

- `docs/deployment/` — Deployment procedures
- `docs/management/` — Day-2 operations
- `docs/maintenance/` — Upgrades, patches, backups
- `docs/troubleshooting/` — Common issues and fixes
- `docs/deployment/operation-server.md` — Operation server requirements and setup
- `docs/deployment/registry-manager.md` — Registry manager (Nexus + Harbor) deployment via Docker Compose
- `ops/ansible/` — Ansible playbooks (os-prep.yml, deploy-registry.yml)
- `ops/bootstrap-op-server.sh` — Operation server bootstrap shell script (runs before Ansible exists)
- `ops/ansible/registry/nexus/docker-compose.yml` — Advanced Docker Compose for Nexus
- `ops/ansible/registry/harbor/docker-compose.yml` — Advanced Docker Compose for Harbor
- `lib/ansible/logging.yml` — Shared Ansible logging/vars configuration
- `lib/ansible/task-wrapper.yml` — Shared Ansible task wrapper for consistent error handling
- `lib/sh/logging.sh` — Shared shell logging/error-handling library

## How to Use This Repository

### Download or Clone

```bash
# Option A: Clone via SSH (recommended)
git clone git@github.com:DavoudTeimouri/CNP.git
cd CNP

# Option B: Download as ZIP from GitHub UI, unzip, then:
cd CNP
```

### Step 0: Prepare the Operation Server

The operation server is the control node that runs all Ansible playbooks. Provision a VM matching `docs/deployment/operation-server.md`, then:

```bash
# SSH into the VM as root or an admin user with sudo

# Run the bootstrap shell script (installs Python, Ansible, creates 'ops' user, sets up vault)
sudo bash ops/bootstrap-op-server.sh

# Replace the generated vault password with your own
echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass
chown ops:ops /workspace/.vault_pass

# Distribute the ops SSH public key to all target nodes
sudo -u ops cat /home/ops/.ssh/id_ed25519.pub
# Add this key to ~/.ssh/authorized_keys on every target node
```

### Step 1: Prepare Operating System on All Nodes

Run on every target node before any role is applied:

```bash
# Switch to ops user
sudo -iu ops
cd /workspace/ansible

# Run OS preparation on all targets
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
```

This sets chrony time reference, disables unnecessary services, disables SELinux (RHEL-based), turns off swap, installs base packages, sets kernel parameters, and hardens SSH.

### Step 2: Deploy Registry Manager (Nexus + Harbor)

Run on a separated server dedicated to hosting repository/registry managers:

```bash
# Add the registry server to inventory.yml under [registry] group, then:

ansible-playbook -i inventory.yml ops/ansible/deploy-registry.yml \
  --vault-password-file /workspace/.vault_pass \
  -e "registry_server=registry.example.com"
```

After deployment:
- Nexus UI: `http://<registry-ip>:8081` (admin/admin123 — change on first login)
- Harbor UI: `https://<registry-ip>` (admin/Harbor12345 — change on first login)

### Step 3: Deploy Cloud-Native Stack on Cluster

Follow `docs/deployment/` for infrastructure provisioning, cluster bootstrap, and application deployment.

## Documents

| Document | Path | Contents |
|---|---|---|
| Operating System Preparation | This README (section 1) | chrony, SELinux, swap, packages, SSH hardening |
| Operation Server | `docs/deployment/operation-server.md` | Hardware/software/network/security specs, bootstrap steps |
| Registry Manager | `docs/deployment/registry-manager.md` | Nexus + Harbor via Docker Compose, hardware, network, backup |
| Deployment | `docs/deployment/README.md` | Prerequisites, infrastructure, cluster bootstrap, apps |
| Management | `docs/management/README.md` | Scaling, configuration, access control, incident response |
| Maintenance | `docs/maintenance/README.md` | Upgrades, patches, backup/restore, certificate rotation |
| Troubleshooting | `docs/troubleshooting/README.md` | Connectivity, scheduling, networking, observability |


## 1. Operating System Preparation

Run on every node before any role is applied. Playbook: `ops/ansible/os-prep.yml`.

### What it does

1. **Time reference** — installs and configures `chrony` with NTP pools (`os_prep_time_manage`).
2. **Unnecessary services** — stops, disables, and masks `avahi-daemon`, `cups`, `bluetooth` (`os_prep_services_disable`).
3. **SELinux** — sets `enforcing=0` on RHEL-family OS when `os_prep_selinux_disable: true`.
4. **Swap** — disables and unmounts swap, comments out swap lines in `/etc/fstab` (`os_prep_swap_off`).
5. **Base packages** — `vim`, `curl`, `wget`, `git`, `tmux`, `htop`, `net-tools`, `iproute`, `bash-completion` (`os_prep_base_packages`).
6. **Kernel parameters** — `ip_forward`, bridge-nf-call-iptables/ip6tables, `vm.swappiness=10` (`os_prep_sysctl`).
7. **SSH hardening** — disables root login and password auth (`os_prep_ssh_harden`).

### All settings are variables

See `ops/ansible/vars/main.yml`. Override per host/group via inventory or `-e`.

### Run

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass
```

### Credentials (secure)

All credentials live in `ops/ansible/group_vars/all/vault.yml`, encrypted with **ansible-vault**. Never commit plaintext secrets.

```bash
# Create/edit vault
ansible-vault create ops/ansible/group_vars/all/vault.yml --vault-password-file /workspace/.vault_pass

# View vault
ansible-vault view ops/ansible/group_vars/all/vault.yml --vault-password-file /workspace/.vault_pass
```

Store the vault password file (`/workspace/.vault_pass`) with `chmod 600` and never commit it.

## Operation server

- Installed: Ansible 2.19.15
- Playbooks stored: `/workspace/project/github/public-repository/CNP/ops/ansible/`
- Inventory: `inventory.yml` (control_plane = ops-server/local, workers = empty target list)
- SSH key already configured for `git@github.com`

## Roadmap

- [x] Repository setup (SSH, description, topics)
- [x] Generic OS preparation playbook + vaulted credentials
- [ ] Deployment docs (prerequisites, bootstrap, apps)
- [ ] Management docs (scaling, config, access control)
- [ ] Maintenance docs (upgrades, patches, backups)
- [ ] Troubleshooting docs (connectivity, scheduling, networking, observability)

---

## Mandatory Logging & Error/Warning Handling

All playbooks, scripts, and tools in this repository **must** follow the unified logging and error/warning handling framework. This is a non-negotiable rule that applies to:

- Ansible playbooks (`ops/ansible/*.yml`)
- Shell scripts (`ops/*.sh`, `ops/ansible/*.sh`)
- Any future automation components

### Framework Overview

| Component | Library | Purpose |
|---|---|---|
| Ansible vars | `lib/ansible/logging.yml` | `ansible_log_level`, `ansible_fail_fast`, `ansible_ignore_errors_default` |
| Ansible tasks | `lib/ansible/task-wrapper.yml` | Reusable task wrapper with register/failed_when/debug/fail pattern |
| Shell scripts | `lib/sh/logging.sh` | `log_info/warn/error/debug`, `log_step`, `run_cmd`/`run_cmd_ignore`, ERR/EXIT traps |

### Mandatory Rules

#### For Ansible Playbooks

1. **Include logging vars** in every playbook:
   ```yaml
   vars_files:
     - ../../lib/ansible/logging.yml
   ```

2. **Every task must**:
   - Register its result: `register: <var>`
   - Set `failed_when: false` (failures handled explicitly)
   - Set `changed_when: <var>.changed`
   - Have a debug log task when log_level allows:
     ```yaml
     - name: "LOG: <task name>"
       ansible.builtin.debug:
         msg: "<task name>: {{ 'changed' if <var>.changed else 'ok' }}{{ ' - FAILED' if <var>.failed else '' }}"
       when: ansible_log_level in ['info', 'debug']
     ```

3. **Fail fast behavior** controlled by `ansible_fail_fast` var (default: `false`)

4. **Pre/post tasks** for playbook start/completion logging

5. **Use `lib/ansible/task-wrapper.yml`** for consistent task execution pattern

#### For Shell Scripts

1. **Source shared library** before any logic:
   ```bash
   source "$(dirname "${BASH_SOURCE[0]}")/../lib/sh/logging.sh"
   ```

2. **Set `__TOTAL_STEPS`** for progress tracking

3. **Wrap every command** with `run_cmd` (fails on error) or `run_cmd_ignore` (continues on error)

4. **All output through logging functions**:
   - `log_info` — normal operations
   - `log_warn` — non-fatal issues (increments warning counter)
   - `log_error` — fatal errors (increments error counter, triggers exit)
   - `log_debug` — verbose output (when `DEBUG=true`)
   - `log_step`/`log_substep` — progress tracking

5. **ERR trap** catches failures with line number and stack trace

6. **EXIT trap** prints summary: duration, steps completed, warnings, errors

### Log Levels

| Level | Description |
|---|---|
| `debug` | Verbose, includes task details and stack traces |
| `info` | Normal operations (default) |
| `warn` | Only warnings and errors |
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

### Update Rule

**This section must be updated after any changes to the project** that affect:
- Logging/error-handling framework
- New playbooks/scripts added
- Library functions modified
- New mandatory rules introduced

Last updated: $(date +%Y-%m-%d)
