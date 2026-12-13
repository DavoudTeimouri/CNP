# Code Review: CNP Repository Changes

**Reviewer**: Independent Senior Reviewer
**Date**: 2026-12-13
**Branch**: main (uncommitted working tree changes)
**Base Commit**: 8a267d7

---

## Executive Summary

**VERDICT: DO NOT MERGE / BLOCKING ISSUES**

The changes introduce **multiple critical defects** that prevent the code from functioning:
1. **Bootstrap script has a syntax error** — will not execute at all
2. **Bootstrap script references undefined variable `OS_PRETTY`** — original bug not fixed
3. **os-prep.yml has YAML parsing error** — invalid escape sequence `\\{`
4. **os-prep.yml references undefined variables** — `os_prep_role_packages`, `os_prep_role_services_enable`, `os_prep_role_sysctl`, `role_name`, `os_prep_new_host_setup`, `os_prep_new_host_role`
5. **Missing file** — `new-host-setup.yml` is referenced but doesn't exist
6. **deploy-filebeat.yml logic regression** — Filebeat now deploys even when `log_server_type: "none"`
7. **deploy-registry.yml overwrite logic bug** — single fact variable used for multiple compose files

---

## Detailed Findings

### 1. `ops/bootstrap-op-server.sh` — CRITICAL

#### 1.1 Syntax Error (Line 304)
```bash
# Line 270-303: if [[ -f "$SQUID_CONF" ]]; then ... fi
# Line 274-303: if [[ "${OVERWRITE_SQUID,,}" == "yes" ]]; then ... fi
# Line 304: else          <-- NO MATCHING if
# Line 305:   log_warn "Squid config not found..."
# Line 306: fi
```
**Result**: `bash -n` fails with `syntax error near unexpected token 'else'`. Script cannot run.

#### 1.2 Unbound Variable `OS_PRETTY` (Line 160)
```bash
# Lines 152-160:
if [[ -f /etc/os-release ]]; then
  . /etc/os-release
  OS_ID="$ID"
else
  log_error "Cannot detect OS..."
  exit 1
fi
log_info "Detected: ${OS_PRETTY}"  # OS_PRETTY never assigned!
```
The fix mentioned in conversation (`OS_PRETTY=${PRETTY_NAME:-${NAME} ${VERSION_ID}}`) was **not applied**. The original error `OS_PRETTY: unbound variable` persists.

#### 1.3 Logic Issue: Vault Password Overwrite Default
Line 227: `OVERWRITE_VAULT="${OVERWRITE_VAULT:-no}"` — default is `no`, but the prompt doesn't indicate this. User pressing Enter keeps old password (may be intentional but unclear).

---

### 2. `ops/ansible/os-prep.yml` — CRITICAL

#### 2.1 YAML Parsing Error (Line 72)
```yaml
msg: "Kernel update: {{ ... else 'ok' }}\\{ ' - FAILED' if ... else '' }}"
```
The `\\{` is an invalid escape sequence in YAML double-quoted strings. Use `\{` or just `{` (no escaping needed for `{` in double quotes).

**Verified**: `ansible-playbook --syntax-check` fails with:
```
[ERROR]: YAML parsing failed: While parsing a quoted scalar found unknown escape character.
Origin: .../os-prep.yml:72:191
```

#### 2.2 Undefined Variables (Multiple Locations)
| Variable | Referenced At | Defined in vars/main.yml? |
|---|---|---|
| `os_prep_role_packages` | Lines 121, 124-127, 136 | ❌ No |
| `os_prep_role_services_enable` | Lines 145, 147-150, 159 | ❌ No |
| `os_prep_role_sysctl` | Lines 170, 172-175, 184 | ❌ No |
| `role_name` | Lines 125, 134, 137, 148, 157, 160, 173, 182, 185 | ❌ No (expected via `-e` or inventory) |
| `os_prep_new_host_setup` | Line 189 | ❌ No |
| `os_prep_new_host_role` | Line 190 | ❌ No |

**Impact**: Tasks will be skipped silently (when conditions fail) or fail with undefined variable errors.

#### 2.3 Missing File: `new-host-setup.yml` (Line 189)
```yaml
- name: New host onboarding - run role-specific setup
  ansible.builtin.include_tasks: new-host-setup.yml
```
File does not exist in `ops/ansible/`. Playbook will fail at runtime.

---

### 3. `ops/ansible/deploy-filebeat.yml` — HIGH

#### 3.1 Logic Regression: Missing Guards on Most Tasks
The condition `when: log_server_type != 'none' and log_forwarder == 'filebeat'` was **removed from tasks 71-269** but kept only on the prerequisites block (lines 34-69).

**Before**: All Filebeat tasks guarded by log server type check
**After**: Repository setup, package install, config rendering, cert copy, service start all run unconditionally

**Impact**: Filebeat installs and runs even when `log_server_type: "none"` (the new default in vars/main.yml). Wastes resources, may fail on missing ELK credentials.

---

### 4. `ops/ansible/deploy-registry.yml` — MEDIUM

#### 4.1 Overwrite Decision Logic Bug (Lines 94-127)
```yaml
# Line 94-97: Sets single fact (NOT in loop)
- set_fact: compose_conf_overwrite: "{{ registry_config_overwrite }}"
  when: registry_config_overwrite in ['yes', 'no']

# Line 99-106: Loops over compose, prompts per file
- pause: prompt: "Compose file already exists at ..."
  loop: "{{ compose }}"
  register: compose_conf_prompt

# Line 108-114: Loops over prompt results, OVERWRITES same fact each iteration
- set_fact: compose_conf_overwrite: "{{ compose_conf_prompt.results[item.item].user_input | default('no') | lower }}"
  loop: "{{ compose_conf_prompt.results | default([]) }}"

# Line 116-127: Deploys ALL files using SINGLE fact value
- copy: ...
  loop: "{{ compose }}"
  when: compose_conf_overwrite == 'yes'
```

**Bug**: Only the last compose file's prompt decision is used for ALL files. If user says "yes" to first, "no" to second → both get "no" (or vice versa).

---

### 5. `ops/ansible/vars/main.yml` — MEDIUM

#### 5.1 Missing Variable Definitions
The following variables are referenced in `os-prep.yml` but not defined:
- `os_prep_role_packages` (dict keyed by role_name)
- `os_prep_role_services_enable` (dict keyed by role_name)
- `os_prep_role_sysctl` (dict keyed by role_name)
- `os_prep_new_host_setup` (bool)
- `os_prep_new_host_role` (string)

#### 5.2 `log_server_type` Default Changed to "none" (Line 107)
```yaml
log_server_type: "none"  # Was "elk"
```
This is a behavior change. Combined with deploy-filebeat.yml regression (Finding 3.1), Filebeat will still deploy but with no log server configured.

---

### 6. `README.md` — LOW

#### 6.1 Last Updated Date Hardcoded
Line 327: `Last updated: 2025-12-11` — should be auto-generated or at least current date (2026-12-13).

#### 6.2 Documentation References
References `docs/deployment/inventory.md` which may not exist (not verified).

---

## Verification Summary

| Artifact | Syntax Check | Manual Review | Issues Found |
|---|---|---|---|
| `bootstrap-op-server.sh` | ❌ FAIL (bash -n) | ✅ | Syntax error, unbound var |
| `os-prep.yml` | ❌ FAIL (ansible-playbook) | ✅ | YAML escape, undefined vars, missing file |
| `deploy-filebeat.yml` | ✅ PASS | ✅ | Logic regression (guards removed) |
| `deploy-lb.yml` | ✅ PASS | ✅ | Overwrite logic appears correct |
| `deploy-registry.yml` | ✅ PASS | ✅ | Overwrite logic bug (single fact) |
| `vars/main.yml` | N/A (vars file) | ✅ | Missing var definitions |
| `new-host-setup.yml` | N/A | ✅ | **File missing** |

---

## Recommended Next Steps (Priority Order)

1. **Fix bootstrap-op-server.sh syntax error** (line 304) — remove stray `else` or restructure Squid config logic
2. **Fix OS_PRETTY assignment** in bootstrap-op-server.sh (after sourcing /etc/os-release)
3. **Fix YAML escape** in os-prep.yml line 72: change `\\{` to `\{` or `{`
4. **Define missing variables** in vars/main.yml:
   - `os_prep_role_packages: {}`
   - `os_prep_role_services_enable: {}`
   - `os_prep_role_sysctl: {}`
   - `os_prep_new_host_setup: false`
   - `os_prep_new_host_role: ""`
5. **Create `ops/ansible/new-host-setup.yml`** or remove the include_tasks reference
6. **Restore guards** in deploy-filebeat.yml for `log_server_type != 'none' and log_forwarder == 'filebeat'` on all Filebeat tasks
7. **Fix deploy-registry.yml overwrite logic** — use per-item facts or dict for overwrite decisions
7. **Update README.md** last updated date
8. **Run full syntax checks** on all playbooks after fixes
9. **Test bootstrap script** on clean VM before committing

---

## Notes

- The conversation claims commit `8c5c5b2` was pushed, but `git log` shows HEAD at `8a267d7` with uncommitted changes. The pushed commit may not exist on remote or was force-pushed/rebased.
- Several features mentioned in conversation ("config-check/prompt-before-overwrite across all playbooks", "OS update capability", "customizable host/role onboarding") are partially implemented but have the defects documented above.
- The `deploy-lb.yml` overwrite implementation appears correct and can serve as a reference pattern for fixing `deploy-registry.yml`.