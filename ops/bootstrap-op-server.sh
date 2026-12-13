#!/usr/bin/env bash
# Operation Server Bootstrap Script
# Run as root or with sudo on a fresh VM before any Ansible playbook exists.
# This prepares the control node so it can run Ansible playbooks for target nodes.
#
# Usage: curl -fsSL ... | bash   or   sudo bash ops/bootstrap-op-server.sh

set -euo pipefail

# ============================================================================
# LOGGING & ERROR HANDLING FRAMEWORK
# ============================================================================

readonly LOG_FILE="/var/log/op-server-bootstrap.log"
exec > >(tee -a "${LOG_FILE}") 2>&1

# 0. Sanity check: must run as root
if [[ ${EUID} -ne 0 ]]; then
  log_error "This script must be run as root or with sudo."
  exit 1
fi

if [[ -t 1 ]]; then
  readonly RED='\033[0;31m'
  readonly YELLOW='\033[1;33m'
  readonly GREEN='\033[0;32m'
  readonly BLUE='\033[0;34m'
  readonly CYAN='\033[0;36m'
  readonly NC='\033[0m'
else
  readonly RED=''
  readonly YELLOW=''
  readonly GREEN=''
  readonly BLUE=''
  readonly CYAN=''
  readonly NC=''
fi

STEP=0
TOTAL_STEPS=14
ERRORS=0
WARNINGS=0
START_TIME=$(date +%s)

log_timestamp() { date '+%Y-%m-%d %H:%M:%S'; }

log_raw() { echo -e "$*"; }

log_info() { log_raw "${BLUE}[$(log_timestamp)] [INFO]${NC} $*"; }

log_warn() {
  log_raw "${YELLOW}[$(log_timestamp)] [WARN]${NC} $*"
  ((WARNINGS++)) || true
}

log_error() {
  log_raw "${RED}[$(log_timestamp)] [ERROR]${NC} $*" >&2
  ((ERRORS++)) || true
}

log_debug() {
  if [[ "${DEBUG:-false}" == "true" ]]; then
    log_raw "${CYAN}[$(log_timestamp)] [DEBUG]${NC} $*"
  fi
}

log_step() {
  ((STEP++)) || true
  log_raw ""
  log_raw "${GREEN}=== Step ${STEP}/${TOTAL_STEPS}: $* ===${NC}"
}

log_substep() { log_raw "  ${CYAN}->${NC} $*"; }

log_success() { log_raw "  ${GREEN}✓${NC} $*"; }

log_failure() { log_raw "  ${RED}✗${NC} $*"; }

error_handler() {
  local line_no=$1
  local cmd=$2
  local exit_code=$3
  log_error "Command failed at line ${line_no}: ${cmd} (exit code: ${exit_code})"
  log_error "Stack trace: ${FUNCNAME[*]}"
}
trap 'error_handler ${LINENO} "${BASH_COMMAND}" $?' ERR

cleanup_handler() {
  local exit_code=$?
  local duration=$(( $(date +%s) - START_TIME ))
  log_raw ""
  log_raw "${GREEN}=== Bootstrap Summary ===${NC}"
  log_info "Duration: ${duration}s"
  log_info "Steps completed: ${STEP}/${TOTAL_STEPS}"
  log_info "Warnings: ${WARNINGS}"
  log_info "Errors: ${ERRORS}"
  if [[ ${ERRORS} -gt 0 ]]; then
    log_error "Bootstrap completed with errors. Check ${LOG_FILE}"
    exit 1
  else
    log_info "Bootstrap completed successfully."
  fi
  exit ${exit_code}
}
trap cleanup_handler EXIT

run_cmd() {
  local description="$1"
  shift
  log_substep "${description}"
  log_debug "Running: $*"
  if "$@"; then
    log_success "${description}"
    return 0
  else
    local rc=$?
    log_failure "${description} (exit code: ${rc})"
    return ${rc}
  fi
}

run_cmd_ignore() {
  local description="$1"
  shift
  log_substep "${description}"
  log_debug "Running (ignore errors): $*"
  if "$@"; then
    log_success "${description}"
    return 0
  else
    local rc=$?
    log_warn "${description} failed (exit code: ${rc}) - continuing"
    return 0
  fi
}

check_command() {
  if command -v "$1" &>/dev/null; then
    log_debug "Command '$1' found"
    return 0
  else
    log_debug "Command '$1' not found"
    return 1
  fi
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

# 1. Detect OS
if [[ -f /etc/os-release ]]; then
  . /etc/os-release
  OS_ID="$ID"
  OS_PRETTY="${PRETTY_NAME:-${NAME} ${VERSION_ID}}"
else
  log_error "Cannot detect OS. /etc/os-release missing."
  exit 1
fi

log_info "Detected: ${OS_PRETTY}"

# 2. Install base packages
case "$OS_ID" in
  ubuntu|debian)
    apt-get update -y
    apt-get install -y python3 python3-pip python3-venv git vim tmux htop curl wget jq bash-completion sudo squid yq nginx podman cephadm ceph-common
    ;;
  rhel|rocky|almalinux|centos|fedora)
    dnf install -y python3 python3-pip git vim tmux htop curl wget jq bash-completion sudo squid yq nginx podman cephadm ceph-common
    ;;
  *)
    log_error "Unsupported OS: ${OS_ID}"
    exit 1
    ;;
esac

# 3. Install Ansible via pip (system-wide, latest stable)
pip3 install --break-system-packages 'ansible-core==2.17.4' 'ansible==10.6.0'

# 4. Install Ansible Galaxy collections
ansible-galaxy collection install community.general --force

# 5. Create ops user with passwordless sudo
if ! id ops &>/dev/null; then
  case "$OS_ID" in
    ubuntu|debian) useradd -m -s /bin/bash -G sudo ops ;;
    rhel|rocky|almalinux|centos|fedora) useradd -m -s /bin/bash -G wheel ops ;;
  esac
  log_success "ops user created"
else
  log_info "ops user already exists"
fi

log_info "Configuring passwordless sudo for ops"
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
  log_success "Generated ed25519 key for ops user"
else
  log_info "SSH key already exists for ops user"
fi

log_info "Ops public key (distribute to target nodes):"
log_raw "$(sudo -u ops cat "${OPS_SSH_DIR}/id_ed25519.pub")"

log_step "Creating vault password file"
VAULT_PASS_FILE=/workspace/.vault_pass
if [[ -f "${VAULT_PASS_FILE}" ]]; then
  read -r -p "Vault password file already exists at ${VAULT_PASS_FILE}. Overwrite? (yes/no): " OVERWRITE_VAULT
  OVERWRITE_VAULT="${OVERWRITE_VAULT:-no}"
  if [[ "${OVERWRITE_VAULT,,}" != "yes" ]]; then
    log_info "Vault password file kept: ${VAULT_PASS_FILE}"
  else
    run_cmd "Generating random vault password" bash -c "openssl rand -base64 32 > '${VAULT_PASS_FILE}'"
    log_warn "Generated random vault password at ${VAULT_PASS_FILE} — REPLACE with your actual vault password"
  fi
else
  run_cmd "Generating random vault password" bash -c "openssl rand -base64 32 > '${VAULT_PASS_FILE}'"
  log_warn "Generated random vault password at ${VAULT_PASS_FILE} — REPLACE with your actual vault password"
fi
chown ops:ops "$VAULT_PASS_FILE"
chmod 600 "$VAULT_PASS_FILE"

# 10. Harden SSH
SSHD_CONFIG=/etc/ssh/sshd_config
OVERWRITE_SSH="yes"
if [[ -f "$SSHD_CONFIG" ]]; then
  cp "$SSHD_CONFIG" "$SSHD_CONFIG.bak.$(date +%s)"
  read -r -p "SSH config already exists at ${SSHD_CONFIG}. Overwrite with hardened settings? (yes/no): " OVERWRITE_SSH
  OVERWRITE_SSH="${OVERWRITE_SSH:-yes}"
fi
if [[ "${OVERWRITE_SSH,,}" == "yes" ]]; then
  sed -i 's/^#?PermitRootLogin.*/PermitRootLogin no/' "$SSHD_CONFIG"
  sed -i 's/^#?PasswordAuthentication.*/PasswordAuthentication no/' "$SSHD_CONFIG"
  systemctl reload sshd || systemctl reload ssh
  log_success "SSH config hardened at ${SSHD_CONFIG}"
else
  log_info "SSH config left unchanged at ${SSHD_CONFIG}"
fi

# 11. Clone this repo (if not already present)
REPO_DIR=/workspace/ansible
if [[ ! -d "$REPO_DIR/.git" ]]; then
  echo "Cloning repository..."
  sudo -u ops git clone https://github.com/DavoudTeimouri/CNP.git "$REPO_DIR"
else
  echo "Repository already cloned at $REPO_DIR."
fi

# 12. Configure Squid caching proxy for offline-ready package/registry mirroring
SQUID_CONF=/etc/squid/squid.conf
OVERWRITE_SQUID="yes"
if [[ -f "$SQUID_CONF" ]]; then
  read -r -p "Squid config already exists at ${SQUID_CONF}. Overwrite? (yes/no): " OVERWRITE_SQUID
  OVERWRITE_SQUID="${OVERWRITE_SQUID:-yes}"
fi
if [[ "${OVERWRITE_SQUID,,}" == "yes" ]]; then
  cp "$SQUID_CONF" "${SQUID_CONF}.bak.$(date +%s)"
  # Get ops server IP for explicit ACL
  OP_IP=$(ip route get 1.1.1.1 2>/dev/null | awk '{print $7; exit}')
  if [[ -z "${OP_IP}" ]]; then
    OP_IP=$(hostname -I | awk '{print $1}')
  fi
  cat > "$SQUID_CONF" <<SQUIDEOF
# Squid caching proxy for offline/limited internet environments
http_port 3128
cache_dir ufs /var/spool/squid 5120 16 256
maximum_object_size 1024 MB
cache_mem 256 MB
visible_hostname ops-server
acl localnet src 10.0.0.0/8
acl localnet src 172.16.0.0/12
acl localnet src 192.168.0.0/16
acl localnet src fc00::/7
acl localnet src fe80::/10
acl localhost src 127.0.0.1/32
acl localhost src ::1/128
acl opsserver src ${OP_IP}/32
http_access allow localhost
http_access allow opsserver
http_access allow localnet
http_access deny all
SQUIDEOF
  run_cmd "Enabling Squid service" systemctl enable squid
  run_cmd "Starting Squid service" systemctl restart squid
fi

# 13. Verify all required tools are available
run_cmd "Verifying required tools" bash -c '
  for cmd in ansible-playbook ansible-galaxy pip3 yq curl wget jq git; do
    command -v "$cmd" >/dev/null || { echo "MISSING: $cmd"; exit 1; }
  done
  systemctl is-active --quiet squid || { echo "MISSING: squid service not active"; exit 1; }
  echo "All required tools verified."
'

# 14. Print next steps
cat <<'EOF'
=== Bootstrap Complete ===

Next steps:

1. REPLACE the vault password:
   echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass
   chmod 600 /workspace/.vault_pass
   chown ops:ops /workspace/.vault_pass

2. Configure target nodes to use Squid proxy (port 3128):
   export http_proxy=http://$(hostname -I | awk '{print $1}'):3128
   export https_proxy=http://$(hostname -I | awk '{print $1}'):3128

3. Distribute ops SSH public key to all target nodes:
   sudo -u ops cat /home/ops/.ssh/id_ed25519.pub
   # Add this key to ~/.ssh/authorized_keys on each target node

4. Switch to ops user and run OS preparation:
   sudo -iu ops
   cd /workspace/ansible
   ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass

5. Proceed to deployment docs in docs/deployment/
EOF

echo "=== Bootstrap finished $(date) ==="
