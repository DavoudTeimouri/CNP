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

# 0. Sanity check: must run as root (functions not defined yet — plain echo)
if [[ ${EUID} -ne 0 ]]; then
  echo "[ERROR] This script must be run as root or with sudo." >&2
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
TOTAL_STEPS=13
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
log_step "Detecting OS"
if [[ -f /etc/os-release ]]; then
  . /etc/os-release
  OS_ID="$ID"
  OS_PRETTY="${PRETTY_NAME:-${NAME} ${VERSION_ID}}"
else
  log_error "Cannot detect OS. /etc/os-release missing."
  exit 1
fi

log_info "Detected: ${OS_PRETTY}"

# 2. Choose package source (Internet or internal repository)
log_step "Choosing package source"
PKG_SOURCE="${PKG_SOURCE:-}"
if [[ -z "$PKG_SOURCE" ]]; then
  if [[ -t 0 ]]; then
    read -r -p "Package source: [1] Internet (default repos) [2] Internal repository [1]: " PKG_CHOICE
    case "${PKG_CHOICE:-1}" in
      2) PKG_SOURCE=internal ;;
      *) PKG_SOURCE=internet ;;
    esac
  else
    PKG_SOURCE=internet
  fi
fi

INTERNAL_MIRROR_URL="${INTERNAL_MIRROR_URL:-}"
if [[ "$PKG_SOURCE" == "internal" ]]; then
  if [[ -z "$INTERNAL_MIRROR_URL" && -t 0 ]]; then
    read -r -p "Internal repository base URL (e.g. http://nexus.example.com/repository): " INTERNAL_MIRROR_URL
  fi
  if [[ -z "$INTERNAL_MIRROR_URL" ]]; then
    log_error "Internal source selected but INTERNAL_MIRROR_URL is empty. Set it and re-run."
    exit 1
  fi
  case "$OS_ID" in
    ubuntu|debian)
      cp -a /etc/apt/sources.list "/etc/apt/sources.list.bak.$(date +%s)" 2>/dev/null || true
      echo "deb [trusted=yes] ${INTERNAL_MIRROR_URL%/} ${VERSION_CODENAME:-noble} main restricted universe multiverse" > /etc/apt/sources.list.d/cnp-internal.list
      ;;
    rhel|rocky|almalinux|centos|fedora|ol)
      cp -a /etc/yum.repos.d "/etc/yum.repos.d.bak.$(date +%s)" 2>/dev/null || true
      printf '[cnp-internal]\nname=CNP Internal Repository\nbaseurl=%s\nenabled=1\ngpgcheck=0\n' "${INTERNAL_MIRROR_URL%/}" > /etc/yum.repos.d/cnp-internal.repo
      ;;
  esac
  log_warn "Packages will use internal repository: ${INTERNAL_MIRROR_URL} (revert: remove cnp-internal source files)"
else
  log_info "Package source: Internet (default ${OS_ID} repositories)"
fi

# 3. Install base packages (from chosen source)
log_step "Installing base packages"
case "$OS_ID" in
  ubuntu|debian)
    run_cmd "apt-get update" apt-get update -y
    run_cmd "Install base packages" apt-get install -y \
      python3 python3-pip python3-venv git vim tmux htop curl wget jq \
      bash-completion sudo squid yq nginx podman
    ;;
  rhel|rocky|almalinux|centos|fedora|ol)
    run_cmd "Install base packages" dnf install -y \
      python3 python3-pip git vim tmux htop curl wget jq bash-completion \
      sudo squid yq nginx podman
    ;;
  *)
    log_error "Unsupported OS: ${OS_ID}"
    exit 1
    ;;
esac

# 3. Install Ansible via pip (system-wide, PEP 668 compat)
log_step "Installing Ansible"
run_cmd "Upgrading pip" pip3 install --upgrade pip --break-system-packages
run_cmd "Installing ansible-core" pip3 install 'ansible-core==2.17.4' --break-system-packages
run_cmd "Installing ansible" pip3 install 'ansible==10.6.0' --break-system-packages

# 4. Install Ansible Galaxy collections
log_step "Installing Ansible Galaxy collections"
run_cmd "Install community.general" ansible-galaxy collection install community.general --force

# 5. Create ops user with passwordless sudo
log_step "Creating ops user"
if ! id ops &>/dev/null; then
  case "$OS_ID" in
    ubuntu|debian) useradd -m -s /bin/bash -G sudo ops ;;
    rhel|rocky|almalinux|centos|fedora|ol) useradd -m -s /bin/bash -G wheel ops ;;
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
log_step "Creating workspace directory structure"
mkdir -p /workspace/ansible /workspace/playbooks /workspace/inventory /workspace/backups /workspace/scripts
chown -R ops:ops /workspace
chmod 755 /workspace /workspace/ansible /workspace/playbooks /workspace/inventory /workspace/backups /workspace/scripts

# 7. Configure git for ops user
log_step "Configuring git for ops user"
sudo -u ops git config --global user.name "Operations"
sudo -u ops git config --global user.email "ops@localhost"
sudo -u ops git config --global init.defaultBranch main

# 8. Setup ops SSH key (generate if missing)
log_step "Setting up ops SSH key"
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

# 9. Create vault password file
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
log_step "Hardening SSH"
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
log_step "Cloning repository"
REPO_DIR=/workspace/ansible
if [[ ! -d "$REPO_DIR/.git" ]]; then
  echo "Cloning repository..."
  sudo -u ops git clone https://github.com/DavoudTeimouri/CNP.git "$REPO_DIR"
else
  echo "Repository already cloned at $REPO_DIR."
fi

# 12. Verify all required tools are available
log_step "Verifying required tools"
run_cmd "Verifying required tools" bash -c '
  for cmd in ansible-playbook ansible-galaxy pip3 yq curl wget jq git; do
    command -v "$cmd" >/dev/null || { echo "MISSING: $cmd"; exit 1; }
  done
  echo "All required tools verified."
'

echo ""
echo "=== Bootstrap Complete ==="
echo ""
echo "Next steps:"
echo "1. REPLACE the vault password:"
echo "   echo 'YOUR_ACTUAL_VAULT_PASSWORD' > /workspace/.vault_pass"
echo "   chmod 600 /workspace/.vault_pass"
echo "   chown ops:ops /workspace/.vault_pass"
echo ""
echo "2. Configure target nodes to use Squid proxy (port 3128):"
echo "   export http_proxy=http://$(hostname -I | awk '{print $1}'):3128"
echo "   export https_proxy=http://$(hostname -I | awk '{print $1}'):3128"
echo ""
echo "3. Distribute ops SSH public key to all target nodes:"
echo "   sudo -u ops cat /home/ops/.ssh/id_ed25519.pub"
echo "   # Add this key to ~/.ssh/authorized_keys on each target node"
echo ""
echo "4. Switch to ops user and run OS preparation:"
echo "   sudo -iu ops"
echo "   cd /workspace/ansible"
echo "   ansible-playbook -i inventory.yml ops/ansible/os-prep.yml --vault-password-file /workspace/.vault_pass"
echo ""
echo "=== Bootstrap finished $(date) ==="