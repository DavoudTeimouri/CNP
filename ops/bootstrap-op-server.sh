#!/usr/bin/env bash
# Operation Server Bootstrap Script (Step 0).
# Description: Turns a fresh VM into the Ansible control node BEFORE any playbook exists:
#   detects OS, preflight-checks required repositories (stops before installing if unreachable),
#   installs base packages + pinned Ansible, creates /workspace layout, root SSH key, optional
#   vault file, SSH compatibility check (read-only), clones this repo, verifies tools.
#   Runs as root via `sudo su -`; creates NO extra user.
# Usage:
#   sudo su - && bash ops/bootstrap-op-server.sh
#   USE_VAULT=yes bash ops/bootstrap-op-server.sh            # also create /workspace/.vault_pass
#   PKG_SOURCE=internal INTERNAL_MIRROR_URL=<mirror> bash ops/bootstrap-op-server.sh
# Notes: 10 logged steps (TOTAL_STEPS must equal log_step call count). Re-runs are safe: existing
#   clone/key are kept, config overwrites prompt/backup first. Log: /var/log/op-server-bootstrap.log.
#   Full detail: docs/step-0-operation-server.md.

set -euo pipefail

# ============================================================================
# LOGGING & ERROR HANDLING FRAMEWORK
# ============================================================================

readonly LOG_FILE="/var/log/op-server-bootstrap.log"
exec > >(tee -a "${LOG_FILE}") 2>&1
umask 077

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
TOTAL_STEPS=10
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
  trap - ERR EXIT
  local duration=$(( $(date +%s) - START_TIME ))
  log_raw ""
  log_raw "${GREEN}=== Bootstrap Summary ===${NC}"
  log_info "Duration: ${duration}s"
  log_info "Steps completed: ${STEP}/${TOTAL_STEPS}"
  log_info "Warnings: ${WARNINGS}"
  log_info "Errors: ${ERRORS}"
  if [[ ${ERRORS} -gt 0 ]]; then
    log_error "Bootstrap completed with errors. Check ${LOG_FILE}"
    exit_code=1
  elif [[ ${exit_code} -ne 0 ]]; then
    log_error "Bootstrap exited with code ${exit_code} (see ${LOG_FILE})"
  else
    exit_code=0
  fi
  exit ${exit_code}
}
trap cleanup_handler EXIT

run_cmd() {
  local description="$1"
  shift
  log_substep "${description}"
  log_debug "Running: $*"
  set +e
  "$@"
  local rc=$?
  set -e
  if [[ ${rc} -eq 0 ]]; then
    log_success "${description}"
    return 0
  else
    log_failure "${description} (exit code: ${rc})"
    return ${rc}
  fi
}

run_cmd_ignore() {
  local description="$1"
  shift
  log_substep "${description}"
  log_debug "Running (ignore errors): $*"
  set +e
  "$@"
  local rc=$?
  set -e
  if [[ ${rc} -eq 0 ]]; then
    log_success "${description}"
    return 0
  else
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

# 2. Show and check required repositories + configuration (stop before installing if unavailable)
log_step "Checking required repositories"
# No interactive choice: source is preset via env (default: internet/default repos).
PKG_SOURCE="${PKG_SOURCE:-internet}"
INTERNAL_MIRROR_URL="${INTERNAL_MIRROR_URL:-}"
INTERNAL_MIRROR_KEYRING="${INTERNAL_MIRROR_KEYRING:-}"
OS_FAMILY="unknown"

case "$OS_ID" in
  ubuntu*|debian|linuxmint|pop|kali|raspbian|neon|elementary|mx|lmde|pardus|deepin|uos|devuan)
    OS_FAMILY="debian"
    if [[ -n "${INTERNAL_MIRROR_URL:-}" ]]; then
      OS_REPO_CHECK_URL="${INTERNAL_MIRROR_URL}"
    else
      case "$OS_ID" in
        ubuntu*|linuxmint|pop|neon|elementary) OS_REPO_CHECK_URL="https://archive.ubuntu.com/ubuntu/" ;;
        kali) OS_REPO_CHECK_URL="https://http.kali.org/kali/" ;;
        raspbian) OS_REPO_CHECK_URL="https://archive.raspbian.org/raspbian/" ;;
        devuan) OS_REPO_CHECK_URL="https://deb.devuan.org/merged/" ;;
        *) OS_REPO_CHECK_URL="https://deb.debian.org/debian/" ;;
      esac
    fi
    ;;
  rhel|rocky|almalinux|centos|fedora|ol|oraclelinux|banneret|asp_linux|cloudlinux|euler|openeuler|alibaba|amazon|amzn|virtuozzo|xenserver|tencentos|eurolinux|kylin|miraclelinux|ascendos|scientific|slc|ovs|oel|psbm)
    OS_FAMILY="redhat"
    if [[ "$PKG_SOURCE" == "internal" ]]; then
      OS_REPO_CHECK_URL="${INTERNAL_MIRROR_URL:-}"
    else
      OS_REPO_CHECK_URL="$(grep -rhE '^(baseurl|mirrorlist|metalink)=' /etc/yum.repos.d/*.repo 2>/dev/null | grep -oE 'https?://[^[:space:]"]+' | head -n1 || true)"
    fi
    ;;
  *) OS_REPO_CHECK_URL="${INTERNAL_MIRROR_URL:-}" ;;
esac

PYPI_INDEX_URL="https://pypi.org/simple/"
GITHUB_REPO_URL="https://github.com/DavoudTeimouri/CNP.git"
CLONE_NEEDED="yes"
[[ -d /workspace/ansible/.git ]] && CLONE_NEEDED="no"

check_repo() {
  local label="$1" url="$2"
  if [[ -z "$url" ]]; then
    log_failure "  UNRESOLVED: ${label} (no repository URL found)"
    return 1
  fi
  log_info "  ${label}: ${url}"
  if curl -fsI -m 10 -o /dev/null "$url"; then
    log_success "  reachable: ${label}"
    return 0
  else
    log_failure "  UNREACHABLE: ${label} (${url})"
    return 1
  fi
}

log_info "Configuration (checked before any install):"
log_info "  OS: ${OS_PRETTY} (${OS_ID})"
log_info "  Package source: ${PKG_SOURCE}${INTERNAL_MIRROR_URL:+ (${INTERNAL_MIRROR_URL})}"
log_info "  Workspace: /workspace (vault: ${USE_VAULT:-no} (opt-in), repo clone: $([[ -d /workspace/ansible/.git ]] && echo already-present-will-skip || echo needed))"
log_info "  Root SSH key: $([[ -f /root/.ssh/id_ed25519 ]] && echo exists-will-keep || echo will-generate)"
log_info "Required repositories:"

REPO_FAIL=0
if [[ "$OS_FAMILY" == "redhat" && "$PKG_SOURCE" != "internal" ]] && command -v dnf >/dev/null 2>&1; then
  log_info "  OS package repository: enabled dnf repositories (metadata refresh)"
  if dnf -q -y makecache; then
    log_success "  reachable: enabled dnf repositories"
  else
    log_failure "  UNREACHABLE: enabled dnf repositories (dnf makecache failed)"
    REPO_FAIL=$((REPO_FAIL+1))
  fi
else
  check_repo "OS package repository" "$OS_REPO_CHECK_URL" || REPO_FAIL=$((REPO_FAIL+1))
fi
check_repo "PyPI (Ansible)" "$PYPI_INDEX_URL" || REPO_FAIL=$((REPO_FAIL+1))
if [[ "$CLONE_NEEDED" == "yes" ]]; then
  check_repo "GitHub (repo clone)" "$GITHUB_REPO_URL" || REPO_FAIL=$((REPO_FAIL+1))
else
  log_info "  GitHub (repo clone): skipped, /workspace/ansible already cloned"
fi

if [[ $REPO_FAIL -gt 0 ]]; then
  log_error "${REPO_FAIL} required repositor(ies) unreachable. Fix network/proxy, or preset PKG_SOURCE=internal INTERNAL_MIRROR_URL=<mirror>. Nothing was installed."
  exit 1
fi

# Disk space minimum for Harbor images + workspace state
AVAIL_MB=$(df -m --output=avail /workspace | tail -1 | tr -d '[:space:]')
if [[ "${AVAIL_MB:-0}" -lt 5120 ]]; then
  log_error "Insufficient disk space on /workspace: ${AVAIL_MB:-0} MB available, 5120 MB required. Nothing was installed."
  exit 1
fi
log_success "  sufficient disk space: ${AVAIL_MB:-0} MB available"

# Only after checks pass: configure internal mirror if preset.
if [[ "$PKG_SOURCE" == "internal" ]]; then
  if [[ -z "$INTERNAL_MIRROR_URL" ]]; then
    log_error "Internal source selected but INTERNAL_MIRROR_URL is empty. Nothing was installed."
    exit 1
  fi
  case "$OS_ID" in
    ubuntu*|debian|linuxmint|pop|kali|raspbian|neon|elementary|mx|lmde|pardus|deepin|uos|devuan)
      cp -a /etc/apt/sources.list "/etc/apt/sources.list.bak.$(date +%s)" 2>/dev/null || true
      CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
      APT_COMPONENTS="main"
      if [[ -z "$CODENAME" ]]; then
        case "$OS_ID" in
          ubuntu*|linuxmint|pop|neon|elementary) CODENAME="noble" ;;
          kali) CODENAME="kali-rolling" ;;
          devuan) CODENAME="daedalus" ;;
          *) CODENAME="trixie" ;;
        esac
      fi
      case "$OS_ID" in
        ubuntu*|linuxmint|pop|neon|elementary) APT_COMPONENTS="main restricted universe multiverse" ;;
      esac
      if [[ -n "$INTERNAL_MIRROR_KEYRING" ]]; then
        if [[ ! -f "$INTERNAL_MIRROR_KEYRING" ]]; then
          log_error "INTERNAL_MIRROR_KEYRING does not exist: ${INTERNAL_MIRROR_KEYRING}"
          exit 1
        fi
        APT_AUTH_OPTION="signed-by=${INTERNAL_MIRROR_KEYRING}"
      else
        APT_AUTH_OPTION="trusted=yes"
        log_warn "Internal apt mirror uses trusted=yes. Set INTERNAL_MIRROR_KEYRING=/path/to/keyring.gpg for signature verification."
      fi
      # Base URL only: apt itself fetches <base>/dists/<codename>/...; do not append /dists here.
      # Mask distro default sources first so only the internal mirror is reachable.
      if [[ -d /etc/apt/sources.list.d ]]; then
        for f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
          [[ -e "$f" ]] || continue
          [[ "$(basename "$f")" == "cnp-internal.list" ]] && continue
          mv -f "$f" "${f}.disabled.$(date +%s)" 2>/dev/null || true
        done
      fi
      echo "deb [${APT_AUTH_OPTION}] ${INTERNAL_MIRROR_URL%/} ${CODENAME} ${APT_COMPONENTS}" > /etc/apt/sources.list.d/cnp-internal.list
      ;;
    rhel|rocky|almalinux|centos|fedora|ol|oraclelinux|banneret|asp_linux|cloudlinux|euler|openeuler|alibaba|amazon|amzn|virtuozzo|xenserver|tencentos|eurolinux|kylin|miraclelinux|ascendos|scientific|slc|ovs|oel|psbm)
      cp -a /etc/yum.repos.d "/etc/yum.repos.d.bak.$(date +%s)" 2>/dev/null || true
      printf '[cnp-internal]\nname=CNP Internal Repository\nbaseurl=%s\nenabled=1\ngpgcheck=0\n' "${INTERNAL_MIRROR_URL%/}" > /etc/yum.repos.d/cnp-internal.repo
      ;;
  esac
  log_warn "Packages will use internal repository: ${INTERNAL_MIRROR_URL} (revert: remove cnp-internal source files)"
else
  log_info "Package source: Internet (default ${OS_ID} repositories)"
fi

# 3. Install base packages (from checked source)
log_step "Installing base packages"
case "$OS_ID" in
  ubuntu*|debian|linuxmint|pop|kali|raspbian|neon|elementary|mx|lmde|pardus|deepin|uos|devuan)
    run_cmd "apt-get update" apt-get update -y
    run_cmd "Install base packages" apt-get install -y \
      python3 python3-pip git vim tmux curl wget jq \
      bash-completion sudo iproute2 net-tools openssh-client openssl
    ;;
  rhel|rocky|almalinux|centos|fedora|ol|oraclelinux|banneret|asp_linux|cloudlinux|euler|openeuler|alibaba|amazon|amzn|virtuozzo|xenserver|tencentos|eurolinux|kylin|miraclelinux|ascendos|scientific|slc|ovs|oel|psbm)
    run_cmd "Install base packages" dnf install -y \
      python3 python3-pip git vim-enhanced tmux curl wget jq bash-completion \
      sudo iproute net-tools openssh-clients openssl
    ;;
  *)
    log_error "Unsupported OS: ${OS_ID}"
    exit 1
    ;;
esac

# 4. Install Ansible via pip (system-wide, PEP 668 compat)
log_step "Installing Ansible"
# No pip self-upgrade: Debian/Ubuntu system pip has no RECORD file, pip cannot uninstall/upgrade itself (uninstall-no-record-file).
if ! python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)'; then
  log_error "Ansible-core 2.17 requires Python >=3.10; detected $(python3 --version 2>&1). Install a newer python3/pip or use a supported OS release. Nothing Ansible-related was installed."
  exit 1
fi
run_cmd "Installing compatible Ansible pins" bash -c "PIP_FLAGS=(); pip3 install --help 2>/dev/null | grep -q -- '--break-system-packages' && PIP_FLAGS+=('--break-system-packages'); pip3 install 'ansible-core==2.17.6' 'ansible==10.6.0' \"\${PIP_FLAGS[@]}\""
run_cmd "Verifying Ansible version" bash -c 'ansible-playbook --version | head -1 | grep -q "ansible \[core: 2.17\."'

# Install collections used by playbooks; ansible.posix is separate from ansible-core/pip bundle.
run_cmd "Installing Ansible collections" ansible-galaxy collection install ansible.posix

# 5. Create workspace directory structure
log_step "Creating workspace directory structure"
mkdir -p /workspace/ansible /workspace/playbooks /workspace/inventory /workspace/backups /workspace/scripts
chown -R root:root /workspace
chmod 755 /workspace /workspace/ansible /workspace/playbooks /workspace/inventory /workspace/backups /workspace/scripts

# No git identity/server configuration here: separate playbook later. Bootstrap only uses git clone.

# 6. Setup root SSH key (generate if missing)
log_step "Setting up root SSH key"
ROOT_SSH_DIR=/root/.ssh
mkdir -p "$ROOT_SSH_DIR"
chmod 700 "$ROOT_SSH_DIR"
if [[ ! -f "$ROOT_SSH_DIR/id_ed25519" ]]; then
  ssh-keygen -t ed25519 -f "$ROOT_SSH_DIR/id_ed25519" -N "" -C "root@$(hostname -f)"
  log_success "Generated ed25519 key for root user"
else
  log_info "SSH key already exists for root user"
fi

log_info "Root public key (distribute to target nodes):"
log_raw "$(cat "${ROOT_SSH_DIR}/id_ed25519.pub")"

# 7. Vault password file (OPTIONAL — only if you use ansible-vault secrets).
#    Default: skip. Ansible runs as root/sudoer over SSH; secrets via -e/vault only if enabled.
#    Existing file prompts before overwrite; generated value is random — replace it, chmod 600.
# Enable: USE_VAULT=yes bash ops/bootstrap-op-server.sh
log_step "Vault password file (optional)"
VAULT_PASS_FILE=/workspace/.vault_pass
USE_VAULT="${USE_VAULT:-no}"
if [[ "${USE_VAULT,,}" == "yes" ]]; then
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
  chown root:root "$VAULT_PASS_FILE"
  chmod 600 "$VAULT_PASS_FILE"
else
  log_info "Vault disabled (USE_VAULT=no, default). Skipping ${VAULT_PASS_FILE}; pass secrets via -e or enable USE_VAULT=yes."
fi

# 8. Check SSH compatibility for control-node role (check only — no hardening, no edits).
#    Reports PermitRootLogin/PasswordAuthentication; warns only. Never touches sshd_config.
log_step "Checking SSH compatibility"
SSHD_CONFIG=/etc/ssh/sshd_config
if [[ -f "$SSHD_CONFIG" ]]; then
  PERMIT_ROOT="$(grep -E '^[[:space:]]*PermitRootLogin' "$SSHD_CONFIG" | tail -1 | awk '{print $2}' || true)"
  PASS_AUTH="$(grep -E '^[[:space:]]*PasswordAuthentication' "$SSHD_CONFIG" | tail -1 | awk '{print $2}' || true)"
  log_info "SSH settings: PermitRootLogin=${PERMIT_ROOT:-<default>} PasswordAuthentication=${PASS_AUTH:-<default>} (no changes made)"
  case "${PERMIT_ROOT,,}" in
    no|prohibit-password|forced-commands-only)
      log_warn "PermitRootLogin is restricted. Ansible from Operation Server must use the user/key allowed by sshd (check sshd_config + authorized_keys). Bootstrap does not change it."
      ;;
  esac
  case "${PASS_AUTH,,}" in
    no)
      log_warn "PasswordAuthentication is disabled. Ensure key-based login works for the Ansible user before running playbooks."
      ;;
  esac
else
  log_warn "No ${SSHD_CONFIG} found — cannot verify SSH settings (no changes made)."
fi

# 9. Clone this repo (if not already present) to /workspace/ansible — every playbook run
#    happens from this clone on the Operation Server. Skipped when .git already exists.
log_step "Cloning repository"
REPO_DIR=/workspace/ansible
if [[ ! -d "$REPO_DIR/.git" ]]; then
  echo "Cloning repository..."
  run_cmd "Cloning CNP repository" git clone -b main https://github.com/DavoudTeimouri/CNP.git "$REPO_DIR"
else
  echo "Repository already cloned at $REPO_DIR."
fi

# 10. Verify all required tools are available (ansible-playbook/galaxy, pip3, curl,
#    wget, jq, git). Failure = bootstrap incomplete; fix from the log before Step 0 prep.
log_step "Verifying required tools"
run_cmd "Verifying required tools" bash -c '
  for cmd in ansible-playbook ansible-galaxy pip3 curl wget jq git; do
    command -v "$cmd" >/dev/null || { echo "MISSING: $cmd"; exit 1; }
  done
  echo "All required tools verified."
'

echo ""
echo "=== Bootstrap Complete ==="
echo ""
echo "Next steps:"
echo "0. (Optional, only if USE_VAULT=yes) REPLACE the vault password (hidden prompt, never echo a plain password or put it in shell history):"
echo "   read -rsp \"Vault password: \" VAULT_PW && echo && umask 077 && printf %s \"\$VAULT_PW\" > /workspace/.vault_pass && unset VAULT_PW"
echo "   chmod 600 /workspace/.vault_pass"
echo "   Then add --vault-password-file /workspace/.vault_pass to playbook commands."
echo ""
echo "1. Distribute root SSH public key to all target nodes:"
echo "   cat /root/.ssh/id_ed25519.pub"
echo "   # Add this key to ~/.ssh/authorized_keys on each target node"
echo ""
echo "2. Run OS preparation (still as root, no vault flag needed by default):"
echo "   cd /workspace/ansible"
echo "   ansible-playbook -i inventory.yml -l op-server ops/ansible/os-prep-common.yml"
echo ""
echo "=== Bootstrap finished $(date) ==="