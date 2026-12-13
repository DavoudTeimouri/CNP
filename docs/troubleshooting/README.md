# Troubleshooting

Step 0 scope only: Operation Server bootstrap and OS preparation.

## Bootstrap fails: "externally-managed-environment" (PEP 668)

Fix is already in `ops/bootstrap-op-server.sh`:

```bash
pip3 install --break-system-packages 'ansible-core==2.17.4' 'ansible==10.6.0'
```

If you see this on a manual run, use a venv instead:
`python3 -m venv /workspace/venv && /workspace/venv/bin/pip install ansible`.

## Bootstrap fails: unsupported OS

Supported: Ubuntu/Debian (`apt`), RHEL/Rocky/AlmaLinux/CentOS/Fedora/Oracle Linux (`dnf`, ID `ol`).
Check `/etc/os-release` — `ID` must match one of those.

## Package source problems

- Internal repo: bootstrap asks `[1] Internet [2] Internal`. Non-interactive runs default to Internet.
- Set without prompt: `PKG_SOURCE=internal INTERNAL_MIRROR_URL=https://repo.example.com/`
- Revert: delete `/etc/apt/sources.list.d/cnp-internal.list` or `/etc/yum.repos.d/cnp-internal.repo`, restore `.bak.<ts>` copy.

## SSH / Ansible cannot connect

```bash
# From operation server as ops user:
sudo -u ops cat /home/ops/.ssh/id_ed25519.pub
# Copy that key into ~/.ssh/authorized_keys on target (chmod 600)

ansible -i inventory.yml all -m ping --vault-password-file /workspace/.vault_pass
```

## Vault

```bash
ls -l /workspace/.vault_pass   # must be 600, owned by ops
echo 'YOUR_PASSWORD' > /workspace/.vault_pass
chmod 600 /workspace/.vault_pass && chown ops:ops /workspace/.vault_pass
```

## Logs

```bash
tail -f /var/log/op-server-bootstrap.log
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  -e os_prep_log_level=debug --vault-password-file /workspace/.vault_pass
```
