# Cloud-Native Stack Guide

One guide for the whole project. Step 0: prepare the Operation Server, then prepare target servers by role from it.

## Prerequisites

- Operation server: Ubuntu 22.04/24.04 or RHEL 8/9 / Rocky / Alma / Oracle Linux
- Root access on operation server via `sudo su -` (no extra user created)
- Reachable repositories on operation server — checked by bootstrap preflight before installing; Internet/default repos unless `PKG_SOURCE=internal` preset (see [Required repositories](#required-repositories-checked-before-anything-installs))

## Requirements

| Item | Value |
|------|-------|
| OS | Latest supported Ubuntu, Oracle Linux, RHEL, Rocky Linux, AlmaLinux |
| CPU / RAM / Disk | 2 vCPU / 4 GB / 100 GB (minimum) |
| Access | root via `sudo su -` (no extra user created) |
| Network | Static IP or reserved DHCP, outbound to required repositories and target nodes (preflight-checked) |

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

## Step 0: Prepare the Operation Server

The operation server is the control node. It runs Ansible playbooks for all target servers.

### Provision the VM

Provision a VM matching [Requirements](#requirements).

### Run bootstrap

```bash
# SSH into the VM, then switch to root (no extra user is created)
sudo su -

# Run bootstrap (installs Python, Ansible, sets up vault)
bash ops/bootstrap-op-server.sh  # checks required repos first, stops if unavailable
```

### Set the vault password

Bootstrap generates a random password at `/workspace/.vault_pass` — replace it with your own via hidden prompt (never `echo` a plain password; it lands in shell history):

```bash
read -rsp "Vault password: " VAULT_PW && echo && umask 077 && printf %s "$VAULT_PW" > /workspace/.vault_pass && unset VAULT_PW
chmod 600 /workspace/.vault_pass
```

Credentials live in `group_vars/all/vault.yml`, encrypted via ansible-vault. The password file is never committed.

### Create inventory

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

### Run OS preparation

```bash
# Run OS preparation (still as root):
cd $REPO_ROOT
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass
```

## Prepare other servers by role

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_role=worker \
  -e os_prep_new_host_setup=true \
  --vault-password-file /workspace/.vault_pass
```

Role packages/services/sysctl from `ops/ansible/vars/main.yml`: `os_prep_role_packages`, `os_prep_role_services_enable`, `os_prep_role_sysctl`.

## Daily flow

```bash
# already root (sudo su -)
cd /workspace/ansible

# Prepare / re-prepare a server (OS level)
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
```

### Add a server

1. Provision VM (enterprise distro: Ubuntu, Oracle Linux, RHEL, Rocky, AlmaLinux).
2. Add host to `inventory.yml`.
3. Distribute root public key: `cat /root/.ssh/id_ed25519.pub` → target `~/.ssh/authorized_keys`.
4. Run OS prep above (role vars in `ops/ansible/vars/main.yml`).

### Configuration changes

Edit `ops/ansible/vars/main.yml`, re-run `os-prep.yml`. Config files prompt before overwrite (`os_prep_config_overwrite=prompt|yes|no`); backups are kept.

## Required repositories (checked before anything installs)

Bootstrap does **not ask** Internet vs internal. Before installing anything it prints the effective configuration and checks every required repository. If any required repo is unreachable, bootstrap stops with the failing URLs and installs nothing.

| Required repository | Default (Internet) | Internal preset |
|---|---|---|
| OS packages (apt) | `archive.ubuntu.com` / `deb.debian.org` | `INTERNAL_MIRROR_URL` |
| OS packages (dnf) | host from existing `/etc/yum.repos.d/*.repo` | `INTERNAL_MIRROR_URL` |
| PyPI (Ansible) | `https://pypi.org/simple/` | same (no internal PyPI support yet) |
| GitHub (repo clone) | `https://github.com/DavoudTeimouri/CNP.git` | skipped if `/workspace/ansible` already cloned |

Preset a mirror without any prompt (environment, before run):

```bash
PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/
```

### Internal repository contract (what bootstrap configures)

| Distro family | File written | Content |
|---------------|--------------|---------|
| Ubuntu/Debian | `/etc/apt/sources.list.d/cnp-internal.list` | `deb [trusted=yes] <INTERNAL_MIRROR_URL> <codename> main restricted universe multiverse` |
| RHEL/Rocky/Alma/CentOS/Fedora/Oracle | `/etc/yum.repos.d/cnp-internal.repo` | `[cnp-internal]` `baseurl=<INTERNAL_MIRROR_URL>` `enabled=1` `gpgcheck=0` |

Mirror requirements:

- **apt:** `<URL>/dists/<codename>/` + `pool/` layout for `main restricted universe multiverse`. Codename from `/etc/os-release` (`VERSION_CODENAME`), fallback `noble` — wrong for Debian (e.g. `bookworm`); set correct mirror per distro.
- **dnf:** `<URL>` must contain `repodata/` + RPMs for this distro/release/arch (single repo, no per-release sub-path handling).

Backups: `/etc/apt/sources.list.bak.<ts>` / `/etc/yum.repos.d.bak.<ts>/`. Revert: remove `cnp-internal.*` file, restore backup if needed.

> Only OS packages use the mirror. PyPI and GitHub are still required and checked; if unavailable bootstrap stops. Fully offline bootstrap (internal PyPI + local repo copy) is not implemented yet.

## Future-run safety (accidental-overwrite protection)

Preflight prints OS, package source, workspace/vault/repo/key state before installing anything. Later steps keep the protection:

- `/workspace/.vault_pass`: prompts before overwrite
- `/etc/ssh/sshd_config`: timestamped backup + prompt before overwrite
- Repo clone: skipped if `/workspace/ansible/.git` exists (no clobber)
- Root SSH key: kept if present
- Internal mirror: originals backed up before write; revert = delete `cnp-internal.*`

## Not in bootstrap (separate playbooks later)

- Container runtime (Podman/Docker) and reverse proxy (nginx/Squid): separate playbooks, on Operation Server or target servers as chosen later — never in bootstrap
- Ansible Galaxy collections: not installed by bootstrap; playbooks use `ansible.builtin.*` + `ansible.posix.*`, which ship with the `ansible` pip package
- Git identity/server configuration: separate playbook later; bootstrap only uses `git clone`

## Workspace (all files live here)

```text
/workspace/
├── .vault_pass          # vault password, chmod 600, never committed
├── ansible/             # this repo clone
├── playbooks/           # local playbooks
├── inventory/           # inventory files
├── backups/             # config backups / revert copies
└── scripts/             # helper scripts
```

## What bootstrap does (10 steps)

1. Detect OS (Ubuntu/Debian or RHEL/Rocky/Alma/CentOS/Fedora/Oracle `ol`)
2. Show + check required repositories and configuration; stop if any unavailable (nothing installed)
3. Install base packages from checked source
4. Install Ansible via pip (`--break-system-packages`, PEP 668)
5. Create `/workspace/{ansible,playbooks,inventory,backups,scripts}` owned by `root:root`
6. Generate ed25519 SSH key for `root` (public key shown — distribute to targets)
7. Create `/workspace/.vault_pass` (asks before overwrite)
8. Harden SSH (asks before overwrite, timestamped backup first)
9. Clone repo to `/workspace/ansible` if missing
10. Verify tools (`ansible-playbook`, `ansible-galaxy`, `pip3`, `yq`, `curl`, `wget`, `jq`, `git`)

Every step: logged, `failed_when: false` pattern in playbooks, config overwrite prompts, timestamped backups. Revert = restore backup file, or delete `cnp-internal` source / restore `.bak.*` config.

## Distros supported

Ubuntu/Debian (`apt`), RHEL/Rocky/AlmaLinux/CentOS/Fedora/Oracle Linux (`dnf`). Playbooks use `ansible_os_family` + `ansible_pkg_mgr`. No distro-specific paths beyond that.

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

## Maintenance

### Update bootstrap tools

```bash
sudo su - && bash ops/bootstrap-op-server.sh
# Re-run is safe: existing vault/SSH configs prompt before overwrite,
# timestamped backups (.bak.<ts>) are kept for revert.
```

### Upgrade Ansible

```bash
pip3 install --upgrade 'ansible-core==2.17.4' 'ansible==10.6.0' --break-system-packages
```

### Backup / revert

```bash
# Config backups created by bootstrap:
ls /etc/ssh/sshd_config.bak.* /etc/apt/sources.list.bak.* 2>/dev/null
ls /etc/yum.repos.d.bak.* 2>/dev/null

# Revert internal-repo config:
rm -f /etc/apt/sources.list.d/cnp-internal.list /etc/yum.repos.d/cnp-internal.repo

# Vault password lives outside repo:
ls -l /workspace/.vault_pass   # chmod 600, owned by root
cp -a /workspace/backups/ /workspace/backups.prev/
```

## Troubleshooting

### Bootstrap fails: "externally-managed-environment" (PEP 668)

Fix is already in `ops/bootstrap-op-server.sh`:

```bash
pip3 install --break-system-packages 'ansible-core==2.17.4' 'ansible==10.6.0'
```

If you see this on a manual run, use a venv instead: `python3 -m venv /workspace/venv && /workspace/venv/bin/pip install ansible`.

### Bootstrap fails: unsupported OS

Supported: Ubuntu/Debian (`apt`), RHEL/Rocky/AlmaLinux/CentOS/Fedora/Oracle Linux (`dnf`, ID `ol`). Check `/etc/os-release` — `ID` must match one of those.

### Package source problems

- No prompt: bootstrap preflight-checks OS repo, PyPI, and GitHub (when clone needed) and stops if any is unreachable.
- Preset mirror: `PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/`
- Revert: delete `/etc/apt/sources.list.d/cnp-internal.list` or `/etc/yum.repos.d/cnp-internal.repo`, restore `.bak.<ts>` copy.

### SSH / Ansible cannot connect

```bash
# From operation server (as root):
cat /root/.ssh/id_ed25519.pub
# Copy that key into ~/.ssh/authorized_keys on target (chmod 600)

ansible -i inventory.yml all -m ping --vault-password-file /workspace/.vault_pass
```

### Vault

```bash
ls -l /workspace/.vault_pass   # must be 600, owned by root
read -rsp "Vault password: " VAULT_PW && echo && umask 077 && printf %s "$VAULT_PW" > /workspace/.vault_pass && unset VAULT_PW
chmod 600 /workspace/.vault_pass
```

### Logs

```bash
tail -f /var/log/op-server-bootstrap.log
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_log_level=debug --vault-password-file /workspace/.vault_pass
```

## Support

Open an issue on GitHub for bugs or feature requests.
Last updated: 2025-12-13
