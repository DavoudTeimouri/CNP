# Cloud-Native Stack Guide

Step-by-step guide for Cloud-Native Stack deployment, management, maintenance and troubleshooting.

## Structure

- `docs/deployment/` — Deployment procedures
- `docs/management/` — Day-2 operations
- `docs/maintenance/` — Upgrades, patches, backups
- `docs/troubleshooting/` — Common issues and fixes
- `docs/deployment/operation-server.md` — Operation server requirements and setup
- `ops/ansible/` — Ansible playbooks (os-prep.yml)
- `ops/bootstrap-op-server.sh` — Operation server bootstrap shell script (runs before Ansible exists)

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
