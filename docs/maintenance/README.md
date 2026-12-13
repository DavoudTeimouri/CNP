# Maintenance

Step 0 scope only: Operation Server and OS-prepared servers.

## Operation Server

### Update bootstrap tools

```bash
sudo bash ops/bootstrap-op-server.sh
# Re-run is safe: existing vault/SSH configs prompt before overwrite,
# timestamped backups (.bak.<ts>) are kept for revert.
```

### Upgrade Ansible

```bash
sudo -iu ops
pip3 install --upgrade 'ansible-core==2.17.4' 'ansible==10.6.0' --break-system-packages
ansible-galaxy collection install community.general --force
```

### Backup / revert

```bash
# Config backups created by bootstrap:
ls /etc/ssh/sshd_config.bak.* /etc/apt/sources.list.bak.* 2>/dev/null
ls /etc/yum.repos.d.bak.* 2>/dev/null

# Revert internal-repo config:
sudo rm -f /etc/apt/sources.list.d/cnp-internal.list /etc/yum.repos.d/cnp-internal.repo

# Vault password lives outside repo:
ls -l /workspace/.vault_pass   # chmod 600, owned by ops
cp -a /workspace/backups/ /workspace/backups.prev/
```

## Target servers (OS prep)

```bash
# Re-run generic OS prep; config overwrite prompts protect existing files
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass

# Role-specific packages/services/sysctl
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_role=<role> -e os_prep_new_host_setup=true \
  --vault-password-file /workspace/.vault_pass
```

## Not in scope yet

Cluster upgrades, certificate rotation, workload scaling — added in later steps once infrastructure playbooks exist.
