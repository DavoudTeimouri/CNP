# Prepare Operation Server (Step 0)

Operation Server = control node. Everything runs from here. It prepares
target servers over SSH with Ansible, and installs/configures/upgrades
whole infrastructure from here. Nothing else is deployed in this step.

## Requirements

| Item | Value |
|------|-------|
| OS | Latest supported Ubuntu, Oracle Linux, RHEL, Rocky Linux, AlmaLinux |
| CPU / RAM / Disk | 2 vCPU / 4 GB / 100 GB (minimum) |
| Access | root or sudo on the VM |
| Network | Static IP or reserved DHCP, outbound to package source and target nodes |

## Package source (asked during bootstrap)

Bootstrap asks:

```text
Package source: [1] Internet (default repos) [2] Internal repository [1]:
```

- **Internet:** default apt/dnf repositories. Non-interactive runs default to Internet.
- **Internal:** prompts for base URL, writes `cnp-internal` apt source or dnf repo (originals backed up with timestamp). Revert = delete the `cnp-internal` source file.
- Override without prompt: `PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/` before running.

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
# as root / sudo on fresh VM
sudo bash ops/bootstrap-op-server.sh

# replace generated vault password
echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass && chown ops:ops /workspace/.vault_pass

# as ops user: OS prep (Operation Server itself)
sudo -iu ops
cd /workspace/ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
```

## What bootstrap does (13 steps)

1. Detect OS (Ubuntu/Debian or RHEL/Rocky/Alma/CentOS/Fedora/Oracle `ol`)
2. Choose package source (Internet or internal repository)
3. Install base packages from chosen source
4. Install Ansible via pip (`--break-system-packages`, PEP 668)
5. Install `community.general` collection
6. Create `ops` user + passwordless sudo (`sudo` group on Debian, `wheel` on RHEL-family)
7. Create `/workspace/{ansible,playbooks,inventory,backups,scripts}` owned by `ops`
8. Configure git for `ops`
9. Generate ed25519 SSH key for `ops` (public key shown — distribute to targets)
10. Create `/workspace/.vault_pass` (asks before overwrite)
11. Harden SSH (asks before overwrite, timestamped backup first)
12. Clone repo to `/workspace/ansible` if missing
13. Verify tools (`ansible-playbook`, `ansible-galaxy`, `pip3`, `yq`, `curl`, `wget`, `jq`, `git`)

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
