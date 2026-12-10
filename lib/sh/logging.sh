#!/usr/bin/env bash
# Shared Shell Logging/Error Handling Library
# Source in scripts with:
#   source "$(dirname "${BASH_SOURCE[0]}")/../../lib/sh/logging.sh"
#
# Mandatory rules for all shell scripts:
# 1. set -euo pipefail
# 2. Source this library before any logic
# 3. Every command wrapped with run_cmd / run_cmd_ignore
# 4. All output goes through log_* functions (not raw echo)
# 5. ERR trap catches failures; EXIT trap prints summary

# Prevent multiple sourcing
[[ -n "${__LOGGING_SH_LOADED:-}" ]] && return 0
readonly __LOGGING_SH_LOADED=1

# ============================================================================
# CONFIGURATION
# ============================================================================

# Log file (override before sourcing)
: "${LOG_FILE:=/var/log/$(basename "${0}").log}"
exec > >(tee -a "${LOG_FILE}") 2>&1

# Colors
if [[ -t 1 ]]; then
  readonly __RED='\033[0;31m'
  readonly __YELLOW='\033[1;33m'
  readonly __GREEN='\033[0;32m'
  readonly __BLUE='\033[0;34m'
  readonly __CYAN='\033[0;36m'
  readonly __NC='\033[0m'
else
  readonly __RED=''
  readonly __YELLOW=''
  readonly __GREEN=''
  readonly __BLUE=''
  readonly __CYAN=''
  readonly __NC=''
fi

# State
__STEP=0
__TOTAL_STEPS=0
__ERRORS=0
__WARNINGS=0
__START_TIME=$(date +%s)

# ============================================================================
# LOGGING FUNCTIONS
# ============================================================================

__timestamp() { date '+%Y-%m-%d %H:%M:%S'; }

__raw() { echo -e "$*"; }

log_info() {
  __raw "${__BLUE}[$(__timestamp)] [INFO]${__NC} $*"
}

log_warn() {
  __raw "${__YELLOW}[$(__timestamp)] [WARN]${__NC} $*"
  ((__WARNINGS++)) || true
}

log_error() {
  __raw "${__RED}[$(__timestamp)] [ERROR]${__NC} $*" >&2
  ((__ERRORS++)) || true
}

log_debug() {
  if [[ "${DEBUG:-false}" == "true" ]]; then
    __raw "${__CYAN}[$(__timestamp)] [DEBUG]${__NC} $*"
  fi
}

log_step() {
  ((__STEP++)) || true
  __raw ""
  __raw "${__GREEN}=== Step ${__STEP}/${__TOTAL_STEPS}: $* ===${__NC}"
}

log_substep() { __raw "  ${__CYAN}->${__NC} $*"; }

log_success() { __raw "  ${__GREEN}✓${__NC} $*"; }

log_failure() { __raw "  ${__RED}✗${__NC} $*"; }

# ============================================================================
# ERROR HANDLING
# ============================================================================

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
  local duration=$(( $(date +%s) - __START_TIME ))
  __raw ""
  __raw "${__GREEN}=== Execution Summary ===${__NC}"
  log_info "Duration: ${duration}s"
  log_info "Steps completed: ${__STEP}/${__TOTAL_STEPS}"
  log_info "Warnings: ${__WARNINGS}"
  log_info "Errors: ${__ERRORS}"
  if [[ ${__ERRORS} -gt 0 ]]; then
    log_error "Execution completed with errors. Check ${LOG_FILE}"
    exit 1
  else
    log_info "Execution completed successfully."
  fi
  exit ${exit_code}
}
trap cleanup_handler EXIT

# ============================================================================
# HELPERS
# ============================================================================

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
# INIT
# ============================================================================

__raw "${__GREEN}=== $(basename "${0}") started $(date) ===${__NC}"
log_info "Log file: ${LOG_FILE}"
log_info "Debug mode: ${DEBUG:-false}"
