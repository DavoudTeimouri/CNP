# Prepare Operation Server (Step 0)

Operation Server = control node. Everything runs from here. It prepares
target servers over SSH with Ansible, and installs/configures/upgrades
whole infrastructure from here. Nothing else is deployed in this step.

## Requirements

| Item | Value |
|------|-------|
| OS | Latest supported Ubuntu, Oracle Linux, RHEL, Rocky Linux, AlmaLinux |
| CPU / RAM / Disk | 2 vCPU / 4 GB / 100 GB (minimum) |
| Access | root via `sudo su -` (no extra user created) |
| Network | Static IP or reserved DHCP, outbound to required repositories and target nodes (preflight-checked) |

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

## Run

```bash
# as root on fresh VM (no extra user created)
sudo su -
bash ops/bootstrap-op-server.sh

# replace generated vault password
echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass

# OS prep (Operation Server itself, still as root)
cd /workspace/ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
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

Every step: logged, `failed_when: false` pattern in playbooks, config
overwrite prompts, timestamped backups. Revert = restore backup file,
or delete `cnp-internal` source / restore `.bak.*` config.

## Prepare other servers by role

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_role=worker -e os_prep_new_host_setup=true \
  --vault-password-file /workspace/.vault_pass
```

Role packages/services/sysctl from `ops/ansible/vars/main.yml`:
`os_prep_role_packages`, `os_prep_role_services_enable`, `os_prep_role_sysctl`.

## Distros supported

Ubuntu/Debian (`apt`), RHEL/Rocky/AlmaLinux/CentOS/Fedora/Oracle Linux (`dnf`).
Playbooks use `ansible_os_family` + `ansible_pkg_mgr`. No distro-specific
paths beyond that.
