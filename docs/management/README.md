# Management

Step 0 scope only: running the Operation Server and preparing servers by role.

## Daily flow

```bash
sudo -iu ops
cd /workspace/ansible

# Prepare / re-prepare a server (OS level)
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass

# Prepare a new server with a role
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_role=<role> -e os_prep_new_host_setup=true \
  --vault-password-file /workspace/.vault_pass
```

## Add a server

1. Provision VM (enterprise distro: Ubuntu, Oracle Linux, RHEL, Rocky, AlmaLinux).
2. Add host to `inventory.yml`.
3. Distribute ops public key: `sudo -u ops cat /home/ops/.ssh/id_ed25519.pub` → target `~/.ssh/authorized_keys`.
4. Run OS prep above (role vars in `ops/ansible/vars/main.yml`: `os_prep_role_packages`, `os_prep_role_services_enable`, `os_prep_role_sysctl`).

## Configuration changes

Edit `ops/ansible/vars/main.yml`, re-run `os-prep.yml`. Config files prompt
before overwrite (`os_prep_config_overwrite=prompt|yes|no`); backups are kept.

## Not in scope yet

Scaling, workload changes, RBAC, incident runbooks for clusters — later steps.
