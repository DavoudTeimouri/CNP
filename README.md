# Cloud-Native Stack Guide

An Ansible-driven guide for building a cloud-native stack on enterprise Linux. Start from a single **Operation Server**, prepare it, then use it to prepare every other server and deploy each layer step by step — nothing is deployed from a workstation ad hoc, everything runs from the control node.

## About this repository

| | |
|---|---|
| **Purpose** | Reproducible, offline-capable build-out of a cloud-native stack: control node first, then registry, then infrastructure |
| **Control node** | Operation Server (Step 0) — runs all playbooks over SSH |
| **Automation** | Ansible (`ansible-core` + `ansible` collections via pip); bootstrap is a single root shell script |
| **Targets** | Any Debian-family or RedHat-family distro (see [Supported operating systems](#supported-operating-systems)) |
| **Safety model** | Preflight checks before installs, prompts before overwrites, timestamped backups, per-task logging |
| **Data layout** | All project files on the Operation Server under `/workspace/projects/<project-name>/` |

Roadmap — each step is skippable where noted and builds on the previous:

| Step | Scope | Status |
|------|-------|--------|
| 0 | Operation Server preparation (`ops/bootstrap-op-server.sh`, `ops/ansible/os-prep.yml`) | ✅ Documented below |
| 1 | Internal Repository / Registry Manager (`ops/ansible/deploy-registry.yml`) | ✅ Documented below; skippable |
| 2+ | Infrastructure layers (added step by step) | Planned |

## Prerequisites

- Operation server: any supported Debian-family or RedHat-family release (see [Supported operating systems](#supported-operating-systems))
- Root access on operation server via `sudo su -` (no extra user created)
- Reachable repositories on operation server — checked by bootstrap preflight before installing; Internet/default repos unless `PKG_SOURCE=internal` preset (see [Required repositories](#required-repositories-checked-before-anything-installs))

## Step 0: Prepare the Operation Server

### Requirements

| Item | Value |
|------|-------|
| OS | Any supported Debian-family or RedHat-family release (see [Supported operating systems](#supported-operating-systems)) |
| CPU / RAM / Disk | 2 vCPU / 4 GB / 100 GB (minimum) |
| Access | root via `sudo su -` (no extra user created) |
| Network | Static IP or reserved DHCP, outbound to required repositories (preflight-checked) |

### Required repositories (checked before anything installs)

Bootstrap does **not ask** Internet vs internal. Before installing anything it prints the effective configuration and checks every required repository. If any required repo is unreachable, bootstrap stops with the failing URLs and installs nothing.

| Required repository | Default (Internet) | Internal preset |
|---|---|---|
| OS packages (apt) | `archive.ubuntu.com` (Ubuntu family) / `deb.debian.org` (Debian family) | `INTERNAL_MIRROR_URL` |
| OS packages (dnf) | host from existing `/etc/yum.repos.d/*.repo` | `INTERNAL_MIRROR_URL` |
| PyPI (Ansible) | `https://pypi.org/simple/` | same (no internal PyPI support yet) |
| GitHub (repo clone) | `https://github.com/DavoudTeimouri/CNP.git` | skipped if `/workspace/ansible` already cloned |

Preset a mirror without any prompt (environment, before run):

```bash
PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/
```

**Internal repository contract (what bootstrap configures)**

| Distro family | File written | Content |
|---------------|--------------|---------|
| Ubuntu/Debian family | `/etc/apt/sources.list.d/cnp-internal.list` | `deb [trusted=yes] <INTERNAL_MIRROR_URL> <codename> main restricted universe multiverse` |
| RHEL-family | `/etc/yum.repos.d/cnp-internal.repo` | `[cnp-internal]` `baseurl=<INTERNAL_MIRROR_URL>` `enabled=1` `gpgcheck=0` |

Mirror requirements:

- **apt:** `<URL>/dists/<codename>/` + `pool/` layout for `main restricted universe multiverse`. Codename from `/etc/os-release` (`VERSION_CODENAME`), fallback `noble` — wrong for Debian (e.g. `bookworm`); set correct mirror per distro.
- **dnf:** `<URL>` must contain `repodata/` + RPMs for this distro/release/arch (single repo, no per-release sub-path handling).

Backups: `/etc/apt/sources.list.bak.<ts>` / `/etc/yum.repos.d.bak.<ts>/`. Revert: remove `cnp-internal.*` file, restore backup if needed.

> Only OS packages use the mirror. PyPI and GitHub are still required and checked; if unavailable bootstrap stops. Fully offline bootstrap (internal PyPI + local repo copy) is not implemented yet.

### Future-run safety (accidental-overwrite protection)

Preflight prints OS, package source, workspace/vault/repo/key state before installing anything. Later steps keep the protection:

- `/workspace/.vault_pass`: prompts before overwrite
- `/etc/ssh/sshd_config`: timestamped backup + prompt before overwrite
- Repo clone: skipped if `/workspace/ansible/.git` exists (no clobber)
- Root SSH key: kept if present
- Internal mirror: originals backed up before write; revert = delete `cnp-internal.*`

### Workspace on the Operation Server

```text
/workspace/                       # Operation Server host layout (Step 0)
├── .vault_pass                   # vault password, chmod 600, never committed
├── ansible/                      # this repo clone (control node working dir)
├── playbooks/                    # local playbooks
├── inventory/                    # inventory files
├── backups/                      # config backups / revert copies
└── scripts/                      # helper scripts
# NOTE: project data on OTHER hosts (e.g. registry) lives under
# /workspace/projects/<project>/ on THAT host — see Step 1 host layout.
```

**Path rule (mandatory):** all files, directories, and container volumes for a project live under `/workspace/projects/<project-name>/` — e.g. Nexus data at `/workspace/projects/nexus/data/`, Harbor at `/workspace/projects/harbor/`, Squid cache at `/workspace/projects/squid/squid-cache/`.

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

Create `inventory.yml` at repo root:

```yaml
---
all:
  children:
    operation_server:
      hosts:
        op-server:
          ansible_host: 127.0.0.1
          ansible_connection: local
```

### Run OS preparation

```bash
# Run OS preparation (still as root):
cd $REPO_ROOT
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass
```

### What bootstrap does (10 steps)

1. Detect OS (any Debian-family or RedHat-family `ID` in `/etc/os-release`)
2. Show + check required repositories and configuration; stop if any unavailable (nothing installed)
3. Install base packages from checked source
4. Install Ansible via pip (`--break-system-packages`, PEP 668)
5. Create `/workspace/{ansible,playbooks,inventory,backups,scripts}` owned by `root:root`
6. Generate ed25519 SSH key for `root` (public key shown)
7. Create `/workspace/.vault_pass` (asks before overwrite)
8. Harden SSH (asks before overwrite, timestamped backup first)
9. Clone repo to `/workspace/ansible` if missing
10. Verify tools (`ansible-playbook`, `ansible-galaxy`, `pip3`, `yq`, `curl`, `wget`, `jq`, `git`)

Every step: logged, `failed_when: false` pattern in playbooks, config overwrite prompts, timestamped backups. Revert = restore backup file, or delete `cnp-internal` source / restore `.bak.*` config.

### Configuration

All variables in `ops/ansible/vars/main.yml`. Override via `-e` or inventory.

| Variable | Default | Description |
|----------|---------|-------------|
| `os_prep_log_level` | info | debug, info, warn, error |
| `os_prep_fail_fast` | false | stop on first task failure |
| `os_prep_config_overwrite` | prompt | prompt/yes/no for config files |
| `os_prep_time_manage` | true | manage chrony time sync |
| `os_prep_swap_off` | true | disable swap |
| `os_prep_ssh_harden` | true | disable root login & password auth |

### Mandatory Logging & Error Handling

All playbooks follow unified framework:

1. Every task registers its result
2. Every task sets `failed_when: false`
3. Every task has a debug log
4. Fail fast controlled by `os_prep_fail_fast`
5. Config overwrite prompts ask before overwriting existing files

### Maintenance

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

### Troubleshooting

### Bootstrap fails: "externally-managed-environment" (PEP 668)

Fix is already in `ops/bootstrap-op-server.sh`:

```bash
pip3 install --break-system-packages 'ansible-core==2.17.4' 'ansible==10.6.0'
```

If you see this on a manual run, use a venv instead: `python3 -m venv /workspace/venv && /workspace/venv/bin/pip install ansible`.

### Bootstrap fails: unsupported OS

Supported: any Debian-family or RedHat-family release (see [Supported operating systems](#supported-operating-systems)). Check `/etc/os-release` — `ID` must match one family.

### Package source problems

- No prompt: bootstrap preflight-checks OS repo, PyPI, and GitHub (when clone needed) and stops if any is unreachable.
- Preset mirror: `PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/`
- Revert: delete `/etc/apt/sources.list.d/cnp-internal.list` or `/etc/yum.repos.d/cnp-internal.repo`, restore `.bak.<ts>` copy.

### Vault

```bash
ls -l /workspace/.vault_pass   # must be 600, owned by root
read -rsp "Vault password: " VAULT_PW && echo && umask 077 && printf %s "$VAULT_PW" > /workspace/.vault_pass && unset VAULT_PW
chmod 600 /workspace/.vault_pass
```

### Logs

```bash
tail -f /var/log/op-server-bootstrap.log
```

## Step 1: Internal Repository / Registry Manager

Run from the Operation Server against the target server. You may skip this step entirely and use an existing registry or the Internet for later steps.

### Choose a manager

Playbook asks (preset to skip asking with `-e registry_manager=...`):

| Choice | Manager | Notes |
|--------|---------|-------|
| 1 (default) | **Harbor** | Recommended: OCI registry, proxy-cache replication, RBAC, vulnerability scanning |
| 2 | Nexus Repository | Multi-format (Docker, Maven, npm, PyPI, apt, Helm); heavier |
| 3 | Squid proxy only | Egress cache for offline targets; no registry |
| 4 | Skip | Installs nothing; later steps use your existing registry/Internet |

All customization variables are printed at play start. Override with `-e` or `ops/ansible/vars/main.yml`: `registry_hostname`, ports, `registry_data_root`, `registry_min_free_gb`, `harbor_version`, `nexus_version`, `squid_http_port`, `squid_cache_gb`, `registry_config_overwrite`, `registry_upstreams`, `registry_image_source`, `registry_offline_dir`/`registry_offline_tar`, TLS cert/key paths, admin credentials (vault only).

### Prepare target OS

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_role=registry -e os_prep_new_host_setup=true \
  --vault-password-file /workspace/.vault_pass
```

Deploy playbook re-checks role requirements before installing: free disk ≥ `registry_min_free_gb` (default 100 GB), registry ports free, then installs container runtime if needed.

### Host layout and volumes

On the **registry target host** (not the Operation Server), everything for this step lives under `/workspace/projects/<manager>/`. Data, configs, logs, and bind mounts stay host-visible folders — backup = copy the folder.

```text
/workspace/projects/harbor/
├── docker-compose.yml      # rendered by playbook (overwrite-prompted)
├── config/                 # mounted read-only into containers
│   ├── registry/
│   └── proxy/
├── data/                   # Harbor data volume (registry/database/redis/core/...)
├── logs/                   # container logs (bind-mounted)
└── images/                 # offline tarballs (optional)

# Nexus: /workspace/projects/nexus/{docker-compose.yml,data/,logs/,images/}
# Squid:  /workspace/projects/squid/{squid.conf,squid-cache/,logs/}
```

Container mounts (Harbor example — same pattern for Nexus/Squid):

| Host path (`/workspace/projects/<manager>/…`) | Container path | Mode |
|---|---|---|
| `data/registry` | `/storage` (registry, registryctl) | rw |
| `data/database` | `/var/lib/postgresql/data` | rw, `:z` |
| `data/redis` | `/data` | rw, `:z` |
| `data/core` | `/config/` | ro |
| `data/jobservice` | `/var/log/jobs/` | ro |
| `logs/` | `/var/log/` (+ `/var/log/docker/`, `/var/log/nginx`) | ro |
| `config/registry/`, `config/proxy/` | `/etc/registry/`, `/etc/nginx/` | ro |
| Nexus `data/` | `/nexus-data` | rw |

### Deploy

```bash
# Interactive choice:
ansible-playbook -i inventory.yml -l <registry-host> ops/ansible/deploy-registry.yml \
  --vault-password-file /workspace/.vault_pass

# Preset (pinned versions shown in vars; override freely, e.g.):
ansible-playbook -i inventory.yml -l <registry-host> ops/ansible/deploy-registry.yml \
  -e registry_manager=harbor -e harbor_version=2.13.2 \
  --vault-password-file /workspace/.vault_pass
```

Images are **pinned, never floating `latest` by default** — defaults recommend latest stable at authoring time (`harbor_version=2.13.2`, `nexus_version=3.70.1`); set your own with `-e`. Compose files are templated to `{{ registry_data_root }}/<manager>/`, existing files prompt before overwrite (same framework as `os-prep.yml`).

**First install without a registry (chicken-and-egg):** the manager's own images must come from somewhere before any registry exists. Two supported ways:

- **Online (default `registry_image_source=auto`):** target pulls pinned images from Docker Hub directly. Works when the target has Internet (or a Squid/apt proxy path) — no registry needed yet.
- **Offline tarball:** on any connected machine, export once: `docker save $(docker images --format '{{.Repository}}:{{.Tag}}' | grep -E 'goharbor|sonatype') -o harbor-2.13.2.tar` (adjust name/version), copy the tar to the controller, then replay with `-e registry_image_source=offline` (tar under `{{ registry_data_root }}/<manager>/images/` or set `registry_offline_dir`/`registry_offline_tar`). Playbook `docker load`s it and renders `pull_policy: never`, so Compose never touches the network.

If neither path works (no Internet, no tarball), the playbook logs exactly that and installs nothing usable — fix connectivity or supply the tar, then re-run. Squid choice needs no images (OS package), so it works offline from existing OS media/mirror.

### Use it

- **Harbor:** login at `https://{{ registry_hostname }}`, create a project, add proxy-cache replication rules for upstreams in `registry_upstreams` (Docker Hub, Quay by default; list grows during the project), then `docker login`, tag, and push images.
- **Nexus:** initial admin password in `{{ registry_data_root }}/nexus/data/admin.password`; create docker hosted/proxy repositories for each upstream, then push/pull via the configured ports.
- **Squid:** point targets at `http://{{ registry_hostname }}:{{ squid_http_port }}` via `http_proxy`/`https_proxy` or apt proxy settings.

Skip mode prints the `registry_url` / insecure / credential-vault conventions later steps will consume.

## Supported operating systems

Rule: **Debian family (`apt`) or RedHat family (`dnf`)** — bootstrap accepts any matching `ID` in `/etc/os-release`; playbooks branch only on `ansible_os_family` (`Debian`/`RedHat`) + `ansible_pkg_mgr`. No per-release code paths.

| Family | Accepted `ID`s | Current majors (Dec 2026) | Verified |
|--------|----------------|---------------------------|----------|
| Debian | `debian`, `ubuntu`, `linuxmint`, `pop`, `kali`, `raspbian`, `neon`, `elementary`, `mx`, `lmde`, `pardus`, `deepin`, `uos`, `devuan` | Debian 13 · Ubuntu 26.04 LTS / 24.04 LTS | Code path (apt) + repo-check |
| RedHat | `rhel`, `rocky`, `almalinux`, `centos`, `fedora`, `ol`/`oraclelinux`, Amazon Linux, CloudLinux, openEuler, Alibaba, TencentOS, EuroLinux, Kylin, MiracleLinux, Virtuozzo, XenServer + others in bootstrap case | RHEL/Rocky/Alma 10 · Oracle 10 · Fedora 45 | Code path (dnf) + repo-check |

Not covered (different family/package manager — bootstrap stops with Unsupported OS): SUSE/openSUSE (`zypper`), Arch/Manjaro (`pacman`), Alpine (`apk`/OpenRC), Gentoo, NixOS. Add families deliberately, not by widening claims.

Notes:

- Ubuntu derivatives (Mint, Pop!_OS, Kali…) use the Ubuntu-family repo-check URL; Debian derivatives use Debian's.
- Internal apt mirror codename comes from `VERSION_CODENAME`; Debian fallback is its pretty codename, others fallback `noble` — point `INTERNAL_MIRROR_URL` at a mirror serving your codename.

## Support

Open an issue on GitHub for bugs or feature requests.
Last updated: 2025-12-13
