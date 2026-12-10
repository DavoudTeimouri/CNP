#!/usr/bin/env bash
# Operation Server Bootstrap Script
# Run as root or with sudo on a fresh VM before any Ansible playbook exists.
# This prepares the control node so it can run Ansible playbooks for target nodes.
#
# Usage: curl -fsSL ... | bash   or   sudo bash ops/bootstrap-op-server.sh

set -euo pipefail

LOG=/var/log/op-server-bootstrap.log
exec > >(tee -a "$LOG") 2>&1

echo "=== Operation Server Bootstrap $(date) ==="

# 1. Detect OS
if [[ -f /etc/os-release ]]; then
  . /etc/os-release
  OS_ID="$ID"
else
  echo "Cannot detect OS. /etc/os-release missing." >&2
  exit 1
fi

echo "Detected: $PRETTY_NAME"

# 2. Install base packages
case "$OS_ID" in
  ubuntu|debian)
    apt-get update -y
    apt-get install -y python3 python3-pip python3-venv git vim tmux htop curl wget jq bash-completion sudo
    YQ_URL="https://github.com/mikefarah/yq/releases/latest/download/yq_linux_amd64"
    if ! command -v yq &>/dev/null; then
      wget -qO /usr/local/bin/yq "$YQ_URL"
      chmod +x /usr/local/bin/yq
    fi
    ;;
  rhel|rocky|almalinux|centos|fedora)
    dnf install -y python3 python3-pip git vim tmux htop curl wget jq bash-completion sudo
    if ! command -v yq &>/dev/null; then
      YQ_URL="https://github.com/mikefarah/yq/releases/latest/download/yq_linux_amd64"
      wget -qO /usr/local/bin/yq "$YQ_URL"
      chmod +x /usr/local/bin/yq
    fi
    ;;
  *)
    echo "Unsupported OS: $OS_ID" >&2
    exit 1
    ;;
esac

# 3. Install Ansible via pip (system-wide, latest stable)
pip3 install --upgrade pip
pip3 install 'ansible-core>=2.17' 'ansible>=10'

# 4. Install Ansible Galaxy collections
ansible-galaxy collection install community.general --force

# 5. Create ops user with passwordless sudo
if ! id ops &>/dev/null; then
  case "$OS_ID" in
    ubuntu|debian) useradd -m -s /bin/bash -G sudo ops ;;
    rhel|rocky|almalinux|centos|fedora) useradd -m -s /bin/bash -G wheel ops ;;
  esac
  echo "ops user created."
else
  echo "ops user exists."
fi
echo 'ops ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ops
chmod 440 /etc/sudoers.d/ops
visudo -cf /etc/sudoers.d/ops

# 6. Create workspace directory structure
mkdir -p /workspace/ansible /workspace/playbooks /workspace/inventory /workspace/backups
chown -R ops:ops /workspace
chmod 755 /workspace /workspace/ansible /workspace/playbooks /workspace/inventory /workspace/backups

# 7. Configure git for ops user
sudo -u ops git config --global user.name "Operations"
sudo -u ops git config --global user.email "ops@localhost"
sudo -u ops git config --global init.defaultBranch main

# 8. Setup ops SSH key (generate if missing)
OPS_SSH_DIR=/home/ops/.ssh
sudo -u ops mkdir -p "$OPS_SSH_DIR"
chmod 700 "$OPS_SSH_DIR"
if [[ ! -f "$OPS_SSH_DIR/id_ed25519" ]]; then
  sudo -u ops ssh-keygen -t ed25519 -f "$OPS_SSH_DIR/id_ed25519" -N "" -C "ops@$(hostname -f)"
  echo "Generated ed25519 key for ops user."
else
  echo "SSH key already exists for ops user."
fi

# 9. Create vault password file (user must replace)
VAULT_PASS_FILE=/workspace/.vault_pass
if [[ ! -f "$VAULT_PASS_FILE" ]]; then
  openssl rand -base64 32 > "$VAULT_PASS_FILE"
  echo "Generated random vault password at $VAULT_PASS_FILE — REPLACE with your actual vault password."
else
  echo "Vault password file exists."
fi
chown ops:ops "$VAULT_PASS_FILE"
chmod 600 "$VAULT_PASS_FILE"

# 10. Harden SSH
SSHD_CONFIG=/etc/ssh/sshd_config
cp "$SSHD_CONFIG" "$SSHD_CONFIG.bak.$(date +%s)"
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/' "$SSHD_CONFIG"
sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' "$SSHD_CONFIG"
systemctl reload sshd || systemctl reload ssh

# 11. Clone this repo (if not already present)
REPO_DIR=/workspace/ansible
if [[ ! -d "$REPO_DIR/.git" ]]; then
  echo "Cloning repository..."
  sudo -u ops git clone git@github.com:DavoudTeimouri/CNP.git "$REPO_DIR"
else
  echo "Repository already cloned at $REPO_DIR."
fi

# 12. Print next steps
cat <<'EOF'
=== Bootstrap Complete ===

Next steps:

1. REPLACE the vault password:
   echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
   chmod 600 /workspace/.vault_pass
   chown ops:ops /workspace/.vault_pass

2. Distribute ops SSH public key to all target nodes:
   sudo -u ops cat /home/ops/.ssh/id_ed25519.pub
   # Add this key to ~/.ssh/authorized_keys on each target node

3. Switch to ops user and run OS preparation:
   sudo -iu ops
   cd /workspace/ansible
   ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass

4. Proceed to deployment docs in docs/deployment/
EOF

echo "=== Bootstrap finished $(date) ==="
