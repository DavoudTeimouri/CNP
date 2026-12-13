# Deployment

Step 0 only: prepare the Operation Server. Infrastructure deployment
steps come later, built on this base.

## Step 0 — Operation Server

See [operation-server.md](operation-server.md). Short version:

```bash
sudo bash ops/bootstrap-op-server.sh   # asks: Internet or internal repo?
echo 'YOUR_VAULT_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass && chown ops:ops /workspace/.vault_pass
sudo -iu ops
cd /workspace/ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
```

Playbooks present in this repo: `ops/ansible/os-prep.yml` (+ `new-host-setup.yml` include).

## Prepare target servers by role

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_role=<role> -e os_prep_new_host_setup=true \
  --vault-password-file /workspace/.vault_pass
```

Role customization lives in `ops/ansible/vars/main.yml`.
