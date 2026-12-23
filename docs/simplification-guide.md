# Simplification Guide: Split Vars, Failure Policy, Squid & LOG Removal

<!-- Detailed guide for the simplification series (commits fbc84ff..3dbc30c). What changed, why, how to migrate, how optional examples work. Main guide: ../README.md -->

This guide explains, in detail, the simplification work done after the two-step guide (Step 0 Operation Server, Step 1 Artifact Repository) was functional. Read it if you are upgrading an existing checkout, reviewing why playbooks look the way they do now, or deciding which opt-in examples to adopt.

No behavior of the deployed stacks changed intentionally except where marked **Behavior change**. Everything else is structure: same tasks, same defaults, same paths, smaller and stricter.

| # | Change | Commits | User action |
|---|--------|---------|-------------|
| 1 | Vars split by scope | `fbc84ff` | None (files moved; overrides unchanged) |
| 2 | Blanket `failed_when: false` removed (89 → 27 annotated) | `fbc84ff` | **Behavior change:** failures now stop the play |
| 3 | Squid deploy path removed | `2571ba5` | Use Harbor/Nexus, or install Squid manually |
| 4 | Result-echo + decision LOGs removed → examples | `9fd3285`, `3dbc30c` | Optional: copy from `ops/ansible/examples/` |
| 5 | Low-value inputs removed (`log_level`→bool→gone, `fail_fast`, dead knobs) | `2045dfa`, `3dbc30c` | Replace `log_decisions=false` / `os_prep_log_level=*` usages |
| 6 | Bonus bugfix: `iproute` → `iproute2` (Debian; RedHat keeps `iproute`) | `fbc84ff` | None (was silently masked before) |

---

## 1. Vars split by scope

### Before

One file, `ops/ansible/vars/main.yml` (237 lines, 115 keys), loaded by every playbook. Step 0 (`os-prep-common.yml`) therefore loaded Harbor LDAP/SMTP, Nexus JVM, and Squid ACL variables it never used. Editing risk was diffuse: any change appeared to affect all plays.

### After

| File | Keys | Loaded by |
|------|------|-----------|
| `ops/ansible/vars/common.yml` | 23 | All plays (baseline: chrony, services, SELinux/swap, base packages, updates, role maps, overwrite policy, firewall port assert) |
| `ops/ansible/vars/runtime.yml` | 22 | `os-prep-container-runtime.yml` (+ wrapper import chain) |
| `ops/ansible/vars/artifact.yml` | 15 | `deploy-artifact-repository.yml`, `os-prep-artifact-repository.yml` |
| `ops/ansible/vars/harbor.yml` | 30 | Deploy play (Harbor selected; all manager files load together — see note) |
| `ops/ansible/vars/nexus.yml` | 10 | Deploy play |
| `ops/ansible/vars/load-balancer.yml` | 18 | Step 2 HAProxy + Keepalived (VIPs, VRRP source/interface, stats, packages) |
| `ops/ansible/vars/ceph.yml` | 17 | Step 3 Ceph (MON/OSD groups, devices, networks, image, dashboard) |
| `ops/ansible/vars/squid.yml` | — | **Deleted** (see §3) |

Notes:

- Deploy loads `common + artifact + harbor + nexus` together because the manager choice is resolved at runtime (prompt or `-e artifact_manager=`). Variable *values* are identical to before; only the file they live in changed. Example: `harbor_version` moved `main.yml → harbor.yml`; override unchanged: `-e harbor_version=2.13.2`.
- The duplicated play-level `vars:` block in `os-prep-common.yml` (same defaults repeated inline) was deleted. Single source of truth is now the `vars/` files.
- `squid_service_name` was used with a `| default('squid')` guard but defined nowhere; now explicit (then deleted with Squid in §3).
# Guardrail: `ops/ansible/vars-failure-policy-check.py` asserts every key is defined exactly once across the split files (138 keys today) and every remaining `failed_when: false` carries an annotated reason. Run it after editing vars:

```bash
python3 ops/ansible/vars-failure-policy-check.py
# OK: 138 vars split once; N annotated failure suppressions (1–28)
```

### Migration

Nothing to migrate for `-e` overrides, inventory vars, or vault. If you forked `vars/main.yml` locally, copy your values into the matching split file (search by prefix: `os_prep_*` → `common.yml`, `container_*` → `runtime.yml`, `artifact_*` → `artifact.yml`, `harbor_*` → `harbor.yml`, `nexus_*` → `nexus.yml`).

---

## 2. Failure policy: blanket suppression removed (89 → 13)

### Before

Almost every task carried `failed_when: false` plus a following `LOG` task printing `changed/ok/FAILED`. Consequences:

- A failed package install, template render, or `compose up` logged `FAILED` and the play **continued** — later tasks ran against a half-prepared host.
- Failures were easy to miss in long output; exit code stayed success unless an opt-in fail-fast task fired.
- Real bugs hid for months. Example: base package `iproute` does not exist on Debian (correct name there: `iproute2`; RedHat name is `iproute`). It failed silently every run until this change exposed it.

### After

Default Ansible behavior restored: **a failed task fails the play immediately.** `failed_when: false` survives only where failure is *expected data*, each with an inline annotated reason (27 today):

| Category | Tasks | Why suppression is correct |
|----------|-------|----------------------------|
| Probes | chrony managed-block grep, `.sources` find, offline-tar stat, runtime `--version`, ports `wait_for`, SSH read, swap-unit listing, compose-present check | Non-zero / missing is a valid answer the next task branches on |
| Advisory | `chronyc tracking` | Sync state is reported, never a prep blocker |
| Recommendation-only | hardware facts gather | Disk is informational; must not block deploy |
| Best-effort hygiene | disable avahi/cups/bluetooth | Units may be absent; unconditional stop-task below still fails on real errors |
| Optional | new-host sysctl `include_vars` | Role may legitimately have no sysctl file |

Also removed as now-unreachable: the two `Fail fast if … failed` tasks (base packages, chrony) — the work tasks themselves stop the play. The offline-image-load `fail` task is now **unconditional** on `rc != 0` (previously gated by the deleted `os_prep_fail_fast`).

**Behavior change you will notice:** runs stop at the first real failure with a non-zero exit. That is intentional. Fix the reported cause (missing package, bad config, unreachable repo) and re-run; completed tasks report `ok`.

### `docker/podman load` nuance

The load command keeps `failed_when: false` because the following task converts any `rc != 0` into a clear "re-export tarball" failure. Without that, Ansible's generic command failure hides the remediation. This is deliberate, not an oversight.

---

## 3. Squid removed as a deployable choice

### Why

Squid is an egress forward/cache proxy, not an artifact repository. As a closed-network cache it also lost most of its value: modern repos are HTTPS, and a forward proxy sees only `CONNECT` tunnels it cannot cache. Keeping a full deploy path (template, 17 vars, service handling) for something users usually install in three commands did not survive the simplicity audit.

### What was deleted

- Deploy block: `squid` package install, `squid.conf` render, service enable/restart, and its 3 LOGs
- Prompt choice `[3] Squid`, mapping entries, data dirs (`/workspace/projects/squid/...`)
- `ops/ansible/vars/squid.yml` (17 keys) and `ops/ansible/artifact-repository/squid/squid.conf.j2`
- All `squid` branches in shared tasks (stat loop, overwrite decisions simplified to `docker-compose.yml` only)

Choices are now exactly: `[1] Harbor [2] Nexus [3] Skip`. `-e artifact_manager=squid` is rejected as invalid — deliberately, so stale automation fails loudly instead of silently doing nothing.

### If you still need a proxy (supported manual path)

Squid remains mentioned in README and the Step 1 guide as a **simple solution you install yourself**:

```bash
# On a proxy host (Debian example; dnf equivalent on RedHat-family):
sudo apt install squid && sudo systemctl enable --now squid
# Clients then use:
export http_proxy=http://<proxy-host>:3128 https_proxy=http://<proxy-host>:3128
# apt clients: Acquire::http::Proxy "http://<proxy-host>:3128";
```

Limits to know: HTTPS is pass-through (`CONNECT`, no caching); put package-aware caches where caching matters (Harbor/Nexus proxy repos for OCI, apt-cacher-ng for apt HTTP). This repo no longer automates Squid sizing/ACLs — that code was the cost, not the benefit.

---

## 4. LOG tasks removed → opt-in examples

### Before

49 tasks named `LOG - …`. Two kinds:

1. **Result echoes** (~33): "changed if x.changed else ok" after every work task. Pure duplication of Ansible's own `ok/changed/failed/skipped` + recap. After §2 their `FAILED` branches were unreachable.
2. **Decision dumps** (~16): effective configuration, image source, disk recommendation, ports/runtime hints, ready check, how-to-use guides, chrony validation, SSH report. Real information — but also the bulk of playbook size and output noise.

### After

Playbooks contain **zero** `LOG -` tasks (was 1299 lines across the 5 play files before removal; see `wc -l ops/ansible/*.yml` for current size). Remaining `debug` tasks are only functional warnings that fire on failure (service-disable/swap warnings), the skip explanation, and the new-host summary.

The decision dumps moved, verbatim in substance, to **`ops/ansible/examples/decision-logs.yml`** (11 tasks). That file is loaded by nothing. To use one:

```yaml
# Copy into your playbook after the probe/register it reads, e.g. after:
#   - name: Artifact - check container runtime present
#       register: artifact_runtime_check
# Paste the "LOG - Artifact runtime hint" example right after it.
- name: LOG - Artifact runtime hint
  ansible.builtin.debug:
    msg: >-
      Container runtime check: {{ artifact_runtime_check.stdout | default('not found') | truncate(120) }}.
      ...
```

Or include the whole file conditionally (vars must exist in that play):

```yaml
- ansible.builtin.include_tasks: examples/decision-logs.yml
  when: log_decisions | bool   # your variable now; see §5
```

What each example needs (registers/vars must exist in scope): effective-config dumps need the `*_effective` facts; disk recommendation needs hardware facts (`ansible_mounts`); chrony validation needs `chrony_config_check` + `chrony_tracking`; SSH report needs `ssh_compat_raw`; how-to-use guides need `artifact_*` deployed values. Full prerequisites are in the header comments of the examples file.

Tradeoff accepted: out-of-the-box runs no longer print the resolved effective config or first-use cheat-sheet. They remain one copy-paste away, and the same content lives in `docs/step-1-artifact-repository.md` (§Deploy, §Use it) and `docs/container-runtime.md`.

---

## 5. Low-value inputs removed

| Input | Before | After | Migration |
|-------|--------|-------|-----------|
| `os_prep_fail_fast` | Opt-in stop-on-failure (default off) | **Deleted.** Failures always stop (§2); last gate (service-disable) became unconditional | Remove `-e os_prep_fail_fast=*` from scripts; no effect if left (unused extra var is harmless) |
| `os_prep_log_level` | `debug/info/warn/error` gating 13+ LOGs | **Deleted** (via intermediate `log_decisions: bool`) — no LOGs left to gate | Remove `-e os_prep_log_level=*`; warnings print unconditionally on failure |
| `log_decisions` | Boolean replacement (one release) | **Deleted** with LOGs (§4) | If you copied examples, define it yourself or drop the `when:` |
| `artifact_recommended_cpu/mem_gb` | Tunable print-only numbers | **Deleted;** text inlined (`cpu4/mem8GB` + vendor note) in examples file only | None |
| `harbor_csrf_key` | Empty default → fell back to DB password (unsafe reuse) | **Restored as generated secret** (32 chars, persisted 0600 on target; set via `-e` to pin). Never falls back to DB password | Set via `-e` or leave empty for generate-once |
| `harbor_smtp_identity` | Always rendered empty | **Deleted** (env line removed) | None for default deploys |
| `nexus_extra_opts` | Empty default rendered as empty env | **Deleted** (env line removed) | Pass JVM opts via Nexus UI/config if ever needed |

Kept deliberately (audited, still earning their place): all `*_effective` derived facts, overwrite prompts (`pause` ×8 — safety), manager/runtime/version prompts (bypassable via `-e`), offline tarball vars, Harbor LDAP/SMTP block (template-only, enterprise-relevant), single-use container knobs (MTU, DNS port, live-restore — cheap defaults).

### Migration checklist (existing automation)

```bash
# 1. Drop removed -e flags from scripts/CI (harmless if left, but clean them):
#    os_prep_fail_fast, os_prep_log_level, log_decisions,
#    artifact_recommended_cpu, artifact_recommended_mem_gb,
#    harbor_smtp_identity, nexus_extra_opts, artifact_manager=squid
#    (harbor_csrf_key restored as generated secret — leave in scripts or drop to regenerate)
# 2. Replace artifact_manager=squid jobs with harbor|nexus|skip (see §3 manual Squid).
# 3. If you forked vars/main.yml: redistribute keys per §1 table.
# 4. Rehearse: run with --check --diff and read every change before first real run.
```

---

## How to verify your checkout

```bash
cd /workspace/ansible
python3 ops/ansible/vars-failure-policy-check.py          # vars once + annotated suppressions
bash -n ops/bootstrap-op-server.sh                        # bootstrap syntax
ansible-playbook --syntax-check -i inventory.yml \
  ops/ansible/os-prep-common.yml ops/ansible/os-prep-artifact-repository.yml \
  ops/ansible/os-prep-container-runtime.yml ops/ansible/deploy-artifact-repository.yml \
  ops/ansible/os-prep-external-load-balancer.yml ops/ansible/deploy-external-load-balancer.yml
python3 ops/ansible/load-balancer-template-check.py   # LB render + native validator checks
ansible-playbook -i inventory.yml -l op-server ops/ansible/os-prep-common.yml --check --diff
ansible-playbook -i inventory.yml -l <artifact-host> ops/ansible/deploy-artifact-repository.yml \
  -e artifact_manager=harbor -e harbor_admin_password=... -e harbor_db_password=... --check --diff
grep -Rn 'name: LOG' ops/ansible/*.yml   # expect: no matches
grep -Rni 'squid' ops/ansible/*.yml ops/ansible/vars/*.yml ops/ansible/artifact-repository/  # expect: no matches
```

Environment caveat: `os-prep-common` / runtime `--check` runs need a systemd host (VM/bare metal). In a plain container without `systemctl` they stop at the first service task — that is the sandbox boundary, not a playbook bug; verify those plays on a real target VM.

Related: [Step 0 guide](step-0-operation-server.md) · [Step 1 guide](step-1-artifact-repository.md) · [Container runtime](container-runtime.md) · [Main README](../README.md)
