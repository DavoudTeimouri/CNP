# Step 0: Prepare the Operation Server

<!-- Step 0 guide. Description/usage live in README.md; this file is the full detail for this step. -->

The operation server is the control node. Everything runs from here.

## Requirements
<!-- Section: Requirements -->

| Item | Value |
|------|-------|
| OS | Supported Debian-family or RedHat-family release (see [Supported operating systems](supported-os.md)) |
| Python | **Python ≥3.10 required** by `ansible-core 2.17`; bootstrap checks and stops before Ansible install if default `python3` is older |
| CPU / RAM / Disk | 2 vCPU / 4 GB / 100 GB (minimum) |
| Access | root via `sudo su -` (no extra user created) |
| Network | Static IP or reserved DHCP, outbound to required repositories (preflight-checked) |

## Required repositories (checked before anything installs)
<!-- Section: Required repositories (checked before anything installs) -->

Bootstrap does **not ask** Internet vs internal. Before installing anything it prints the effective configuration and checks every required repository. If any required repo is unreachable, bootstrap stops with the failing URLs and installs nothing.

| Required repository | Default (Internet) | Internal preset |
|---|---|---|
| OS packages (apt) | `archive.ubuntu.com` (Ubuntu family) / `deb.debian.org` (Debian family) | `INTERNAL_MIRROR_URL` |
| OS packages (dnf) | `dnf makecache` against enabled repositories (fails closed) | `INTERNAL_MIRROR_URL` |
| PyPI (Ansible) | `https://pypi.org/simple/` | same (no internal PyPI support yet) |
| GitHub (repo clone) | `https://github.com/DavoudTeimouri/CNP.git` | skipped if `/workspace/ansible` already cloned |

Preset a mirror without any prompt (environment, before run):

```bash
PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/
# Optional signature verification (recommended):
INTERNAL_MIRROR_KEYRING=/root/internal-mirror.gpg PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/
```

**Internal repository contract (what bootstrap configures)**

| Distro family | File written | Content |
|---------------|--------------|---------|
| Ubuntu derivatives | `/etc/apt/sources.list.d/cnp-internal.list` | `deb [signed-by=<keyring>] <URL> <codename> main restricted universe multiverse` (`trusted=yes` only when no keyring is supplied) |
| Debian/other apt derivatives | same | `deb [signed-by=<keyring>] <URL> <codename> main` (`trusted=yes` fallback) |
| RHEL-family | `/etc/yum.repos.d/cnp-internal.repo` | `[cnp-internal]` `baseurl=<INTERNAL_MIRROR_URL>` `enabled=1` `gpgcheck=0` |

Mirror requirements:

- **apt:** mirror serves `<URL>/dists/<codename>/` + `pool/`. The source line uses the **base URL**, not `/dists` — apt appends that path itself. Ubuntu-family components: `main restricted universe multiverse`; other apt families: `main`. Codename from `UBUNTU_CODENAME` (Ubuntu derivatives) or `VERSION_CODENAME`; fallbacks: Ubuntu family `noble`, Debian family `trixie`, Devuan `daedalus`, Kali `kali-rolling`.
- **apt trust:** set `INTERNAL_MIRROR_KEYRING=/path/to/keyring.gpg` for `signed-by=` verification. Without it bootstrap uses `trusted=yes` and warns; use only on a trusted network.
- **dnf:** `<URL>` must contain `repodata/` + RPMs for this distro/release/arch (single repo, no per-release sub-path handling).

Backups: `/etc/apt/sources.list.bak.<ts>` / `/etc/yum.repos.d.bak.<ts>/`. Revert: remove `cnp-internal.*` file, restore backup if needed.

> Only OS packages use the mirror. PyPI and GitHub are still required and checked; if unavailable bootstrap stops. Fully offline bootstrap (internal PyPI + local repo copy) is not implemented yet.

## Future-run safety (accidental-overwrite protection)
<!-- Section: Future-run safety (accidental-overwrite protection) -->

Preflight prints OS, package source, workspace/vault/repo/key state before installing anything. Later steps keep the protection:

- `/workspace/.vault_pass` (only if vault enabled): prompts before overwrite
- `/etc/ssh/sshd_config`: **never edited** — SSH is check-only (compatibility report, no hardening)
- Repo clone: skipped if `/workspace/ansible/.git` exists (no clobber)
- Root SSH key: kept if present
- Internal mirror: originals backed up before write; revert = delete `cnp-internal.*`

## Workspace on the Operation Server
<!-- Section: Workspace on the Operation Server -->

```text
/workspace/                       # Operation Server host layout (Step 0)
├── .vault_pass                   # OPTIONAL vault password (only if vault enabled)
├── ansible/                      # this repo clone (control node working dir)
├── playbooks/                    # local playbooks
├── inventory/                    # inventory files
├── backups/                      # config backups / revert copies
└── scripts/                      # helper scripts
# NOTE: project data on OTHER hosts (e.g. registry) lives under
# /workspace/projects/<project>/ on THAT host — see Step 1 host layout.
```

## Download or Clone
<!-- Section: Download or Clone -->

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

## Run bootstrap
<!-- Section: Run bootstrap -->

```bash
# SSH into the VM, then switch to root (no extra user is created)
sudo su -

# Run bootstrap (installs Python, Ansible; checks required repos first)
bash ops/bootstrap-op-server.sh
```

## Vault (optional)
<!-- Section: Vault (optional) -->

Vault is **opt-in** — default flow needs no vault at all. Ansible connects as **root** (local on Operation Server; SSH key on targets) or as a **sudoer user** with `become: yes` (playbooks already set). No `--vault-password-file` flag by default; secrets via `-e` vars.

Enable only if you want encrypted secrets in the repo:

```bash
USE_VAULT=yes bash ops/bootstrap-op-server.sh   # generates /workspace/.vault_pass
read -rsp "Vault password: " VAULT_PW && echo && umask 077 && printf %s "$VAULT_PW" > /workspace/.vault_pass && unset VAULT_PW
chmod 600 /workspace/.vault_pass
# then add --vault-password-file /workspace/.vault_pass to playbook commands
```

Encrypted credentials live in `group_vars/all/vault.yml`; the password file is never committed. Without vault, that file is simply not decrypted — remove/ignore it so playbooks don't try to load it.

## Create inventory
<!-- Section: Create inventory -->

Create `inventory.yml` at repo root:

```yaml
---
all:
  vars:
    ansible_user: root          # or your sudoer user; playbooks use become: yes
  children:
    operation_server:
      hosts:
        op-server:
          ansible_host: 127.0.0.1
          ansible_connection: local
```

## Run OS preparation
<!-- Section: Run OS preparation -->

```bash
# Run OS preparation (still as root):
cd /workspace/ansible
ansible-playbook -i inventory.yml -l op-server ops/ansible/os-prep-common.yml  # add --vault-password-file only if vault enabled
```

## What bootstrap does (10 steps)
<!-- Section: What bootstrap does (10 steps) -->

1. Detect OS (any Debian-family or RedHat-family `ID` in `/etc/os-release`)
2. Show + check required repositories and configuration; stop if any unavailable (nothing installed)
3. Install base packages from checked source
4. Check Python ≥3.10, then install compatible pins together via pip: `ansible-core==2.17.6` + `ansible==10.6.0` (`--break-system-packages`, PEP 668)
5. Create `/workspace/{ansible,playbooks,inventory,backups,scripts}` owned by `root:root`
6. Generate ed25519 SSH key for `root` (public key shown)
7. Vault password file — OPTIONAL, skipped unless `USE_VAULT=yes`
8. Check SSH compatibility for control-node role (check only — no hardening, no edits)
9. Clone repo to `/workspace/ansible` if missing
10. Verify tools (`ansible-playbook`, `ansible-galaxy`, `pip3`, `curl`, `wget`, `jq`, `git`)

Every step: logged, failures stop the play (only labeled probes suppress), config overwrite prompts, timestamped backups. Revert = restore backup file, or delete `cnp-internal` source / restore `.bak.*` config.

## Configuration
<!-- Section: Configuration -->

Baseline variables live in `ops/ansible/vars/common.yml` (split by scope: `common/runtime/artifact/harbor/nexus/load-balancer.yml`). Override via `-e` or inventory.

| Variable | Default | Description |
|----------|---------|-------------|
| — | — | No log-level variable: Ansible prints ok/changed/failed; decision dumps live in `ops/ansible/examples/decision-logs.yml` (opt-in copy-paste) |
| `os_prep_config_overwrite` | reserved | reserved for future overwrite-gating; not enforced by common prep |
| `os_prep_time_manage` | true | chrony: distro defaults kept; only NTP servers replaced (managed block in main config; Debian `/etc/chrony/sources.d/*.sources` pools backed up + disabled so they do not override) |
| `os_prep_swap_off` | true | disable swap |

## Logging & Error Handling

Playbooks stay small: no LOG echo tasks (Ansible prints `ok/changed/failed/skipped` + recap).
Decision-only dumps (effective config, chrony validation, SSH report, recommendations) were
moved to opt-in examples in `ops/ansible/examples/decision-logs.yml` — copy into your playbook
if you want them. Failures stop the play by default; only labeled probes/advisory checks suppress.
Config overwrite prompts ask before overwriting existing files

## Maintenance
<!-- Section: Maintenance -->

### Update bootstrap tools

```bash
sudo su - && bash ops/bootstrap-op-server.sh
# Re-run is safe: existing configs prompt before overwrite,
# timestamped backups (.bak.<ts>) are kept for revert.
```

### Upgrade Ansible

```bash
pip3 install --upgrade 'ansible-core==2.17.6' 'ansible==10.6.0' --break-system-packages
```

### Backup / revert

```bash
# Config backups created by bootstrap:
ls /etc/apt/sources.list.bak.* /etc/chrony.conf.cnp.bak.* /etc/chrony/chrony.conf.cnp.bak.* /etc/chrony/sources.d/*.cnp.bak.* 2>/dev/null  # revert chrony: restore the .cnp.bak.* file, then restart chrony (Debian) / chronyd (RedHat)
ls /etc/yum.repos.d.bak.* 2>/dev/null

# Revert internal-repo config:
rm -f /etc/apt/sources.list.d/cnp-internal.list /etc/yum.repos.d/cnp-internal.repo

# Vault password (only if enabled) lives outside repo:
ls -l /workspace/.vault_pass   # chmod 600, owned by root; omit if vault disabled
cp -a /workspace/backups/ /workspace/backups.prev/
```

## Troubleshooting
<!-- Section: Troubleshooting -->

### Bootstrap fails: "externally-managed-environment" (PEP 668)

Fix is already in `ops/bootstrap-op-server.sh`:

```bash
pip3 install --break-system-packages 'ansible-core==2.17.6' 'ansible==10.6.0'
```

If you see this on a manual run, use a venv instead: `python3 -m venv /workspace/venv && /workspace/venv/bin/pip install ansible`.

### Bootstrap fails: unsupported OS

Supported: any Debian-family or RedHat-family release (see [Supported operating systems](supported-os.md)). Check `/etc/os-release` — `ID` must match one family.

### Package source problems

- No prompt: bootstrap preflight-checks OS repo, PyPI, and GitHub (when clone needed) and stops if any is unreachable.
- Preset mirror: `PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/`
- Revert: delete `/etc/apt/sources.list.d/cnp-internal.list` or `/etc/yum.repos.d/cnp-internal.repo`, restore `.bak.<ts>` copy.

### Vault (only if enabled)

Default flow needs no vault (root/sudoer SSH). If you enabled it:

```bash
ls -l /workspace/.vault_pass   # must be 600, owned by root
read -rsp "Vault password: " VAULT_PW && echo && umask 077 && printf %s "$VAULT_PW" > /workspace/.vault_pass && unset VAULT_PW
chmod 600 /workspace/.vault_pass
```

### Logs

```bash
tail -f /var/log/op-server-bootstrap.log
```
