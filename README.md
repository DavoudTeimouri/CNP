# Cloud-Native Stack Guide

An Ansible-driven guide for building a cloud-native stack on enterprise Linux — control node first, then artifact repository, then infrastructure — step by step, reproducibly, from one server.

## About this repository
<!-- Section: About this repository -->

**What it is.** A step-by-step build guide plus the automation to execute it. Each step prepares one role on one host, then moves on; you always know exactly what just ran, what it touched, and how to revert it.

**How it works.**

- **One control node does everything.** The *Operation Server* (Step 0) runs every playbook over SSH. Workstations never deploy anything directly.
- **Bootstrap is one script.** `ops/bootstrap-op-server.sh` turns a fresh VM into a control node: checks required repositories first, installs Ansible, workspace, and SSH (vault optional). No extra user — root via `sudo su -`.
- **Playbooks are role-based.** `os-prep-common.yml` prepares any server by role; later steps (`deploy-artifact-repository.yml`, …) each own one layer. Skippable steps install nothing and just document the conventions later steps consume.
- **Safety by construction.** Preflight checks before installs, prompts before overwrites, timestamped backups. Failures stop the play. (Decision LOGs are opt-in examples in `ops/ansible/examples/` — playbooks stay small.)
- **Per-host projects.** Whatever a step deploys lives on *that step's host* under `/workspace/projects/<project-name>/` — data, config, logs, and container bind mounts stay host-visible folders. Nothing project-specific is stored on the Operation Server except the guide and playbooks themselves (`/workspace/ansible/`).
- **Offline-capable by design.** Internet-first defaults, internal-mirror presets for OS packages, and tarball-based first installs where an artifact repository must exist before it can serve images.

**Scope today:** Step 0 (Operation Server), Step 1 (Artifact Repository Manager), Step 2 (External Load Balancer), and Step 3 (Ceph) detailed below; further infrastructure layers follow step by step.

## Prerequisites
<!-- Section: Prerequisites -->

- Operation server: any supported Debian-family or RedHat-family release (see [Supported operating systems](docs/supported-os.md))
- Root access on operation server via `sudo su -` (no extra user created)
- Reachable repositories on operation server — checked by bootstrap preflight before installing; Internet/default repos unless `PKG_SOURCE=internal` preset (see [Required repositories](docs/step-0-operation-server.md#required-repositories-checked-before-anything-installs))
- Host firewall: common prep asserts `os_prep_firewall_ports` (`vars/common.yml`, default `22/tcp`) are allowed by firewalld when running; prep never edits firewalld — open listed ports manually if the assertion fails.

> **Backup/snapshot first — your risk, your server.** This guide puts every control it reasonably can in place: preflight checks before installs, prompts before overwrites, timestamped backups of edited configs, `--check --diff` previews. Those controls reduce mistakes; they do **not** make a run safe on an unknown server. **You must know the current state of each target server yourself** (existing packages, services, ports, disks, configs, local changes) before running anything against it. If a playbook change conflicts with something already on that server, resolving that conflict is your responsibility and your risk. **Take a full backup or VM snapshot of every server before the first change** (and before any re-run that changes more than dry-run/`--check` shows). If you cannot snapshot or back up a server, do not run playbooks against it yet — verify with `--check --diff` first and review every reported change.

## Steps
<!-- Section: Steps -->

### Step 0: Prepare the Operation Server

Control-node bootstrap, workspace, and OS preparation (vault optional). Start here — nothing else runs without it.

- **Runs:** `ops/bootstrap-op-server.sh` (10 steps as root via `sudo su -`), then `ops/ansible/os-prep-common.yml` (common prep only) from the clone at `/workspace/ansible`.
- **Preflight first:** prints effective config and checks OS repo, PyPI, and GitHub (when clone needed) — stops before installing anything if any required repo is unreachable. Internal OS mirror via preset `PKG_SOURCE=internal INTERNAL_MIRROR_URL=...` only.
- **Creates:** Ansible (pinned via pip, `--break-system-packages`), `/workspace/{ansible,playbooks,inventory,backups,scripts}`, root SSH key, SSH compatibility check (no edits), repo clone. Vault password file only if `USE_VAULT=yes`. Chrony keeps distro defaults — only NTP servers change.
- **Safety:** every config write prompts or backs up first; re-runs skip existing clone/key and never clobber silently. Vault (if enabled) via hidden `read -rsp` prompt — never plain `echo` passwords. Ansible otherwise runs as root/sudoer (`become: yes`).
- **Then:** create `inventory.yml` (root or sudoer `ansible_user`), run OS prep — no vault flag needed. Role wrappers (`os-prep-<role>.yml` + `sysctl/<role>.yml`) own per-role packages/services/sysctl; common prep applies no sysctl.

→ [Step 0 guide](docs/step-0-operation-server.md) — requirements, repositories, safety, workspace, bootstrap steps, configuration, logging, maintenance, troubleshooting.

### Step 1: Internal Repository / Artifact Repository Manager

Harbor (recommended) or Nexus — or skip and use an existing artifact-repository/Internet. Runs on its own target host; data under `/workspace/projects/<manager>/` there. (Need only an egress cache/proxy? Install Squid yourself as a simple OS-package proxy and point `http_proxy`/`https_proxy` at it — this repo does not deploy Squid.)

- **Runs:** `ops/ansible/deploy-artifact-repository.yml` from the Operation Server (`-l <artifact-host>`). Prompts `[1] Harbor [2] Nexus [3] Skip`, or preset `-e artifact_manager=...`.
- **Pre-checks:** disk recommendation (`artifact_min_free_gb`, informational only — never blocks), ports free, runtime present check (prepare via runtime playbook, not ad hoc). Decision dumps are opt-in examples.
- **Deploys:** Docker Compose with **user-chosen versions** (prompt default `latest`; preset `-e harbor_version=` / `-e nexus_version=`; supported versions listed in Step 1 guide). Runtime itself prepared separately (`os-prep-container-runtime.yml`: Docker|Podman, bridge/pool, mirrors, insecure registries) — see [Container Runtime Preparation](docs/container-runtime.md). All data/config/logs are host bind-mounts under `/workspace/projects/<manager>/` — writable mounts `rw`, static config `ro`. Config files prompt before overwrite.
- **First install:** online pulls user-chosen-version images direct from Docker Hub, or offline via pre-exported tarball (`artifact_image_source=offline`, `docker/podman load`, `pull_policy: never`).
- **Skip:** installs nothing; logs the `artifact_url`/insecure/credential conventions later steps consume. Use your existing artifact repository or Internet instead.
- **After:** see [Step 1 guide](docs/step-1-artifact-repository.md) — manager comparison, OS prep, host layout/volumes, deploy commands, use-it instructions.

→ [Step 1 guide](docs/step-1-artifact-repository.md) — manager comparison, OS prep, host layout/volumes, deploy commands, use-it instructions.

→ [Simplification guide](docs/simplification-guide.md) — vars split, failure policy, Squid/LOG removal: what changed, why, migration, opt-in examples.

### Step 2: External Load Balancer

HAProxy + Keepalived on at least two servers, with two VRRP VIPs for active/active service. VIP 1 prefers the first host, VIP 2 the second; either node can take over both on failure. No backends are configured until you add them.

- **Runs:** `ops/ansible/os-prep-external-load-balancer.yml`, then `ops/ansible/deploy-external-load-balancer.yml` against `-l external_load_balancer`.
- **Requires:** two or more hosts in the group, two unused IPv4 VIPs, IP-valued `ansible_host` peers, and a shared VRRP-capable L2 path. No container runtime.
- **Configs:** `/etc/haproxy/haproxy.cfg` and `/etc/keepalived/keepalived.conf`; overwrite prompts, candidate-file validation before live replacement, atomic install with backups, HAProxy-version-compatible logging.
- **Later purposes:** append frontends/backends via `lb_haproxy_extra_config`; stats stay on localhost:8404 by default.

→ [Step 2 guide](docs/step-2-external-load-balancer.md) — architecture, inventory, VIP inputs, deploy/verify, failover test, backend examples.

### Step 3: Ceph (separate MON and OSD nodes)

Ceph Squid (v19) on separated MON and OSD hosts: odd-count MON quorum (>= 3), OSD hosts consume explicitly listed/mapped devices only (JBOD, no RAID, no co-location), CRUSH replicated size 3 / min_size 2, telemetry off, dashboard off by default. Two container deployment options:

- **cephadm (repo playbooks):** `os-prep-container-runtime.yml -e container_runtime=docker|podman` prepares the host container engine cephadm pulls images with, then `os-prep-ceph.yml` (imports common itself; adds Ceph repo → cephadm + ceph-common + lvm2 → role sysctl → binary verify; run after the runtime playbook — order common → container-runtime → ceph), then `deploy-ceph.yml` bootstraps cephadm and orchestrates MON/OSD containers itself — cephadm manages the Ceph containers, it does not install Docker/Podman. (`-l 'ceph_mon:ceph_osd'`)
- **raw Docker:** `os-prep-container-runtime.yml -e container_runtime=docker` prepares targets (after common baseline; order common → container-runtime → ceph), then you run raw `ceph-mon`/`ceph-mgr`/`ceph-osd` containers with explicit `--device` mapping and orchestrate them yourself (`deploy-ceph.yml` is cephadm-only`).

- **Requires:** 3+ MON hosts (odd), 2+ OSD hosts, disjoint groups, IP-valued `ansible_host`, root SSH on targets (cephadm bootstraps with root). Disjoint inventory groups `ceph_mon`/`ceph_osd` enforced by both playbooks.
- **Devices:** `ceph_osd_devices: { osd-01: [sdb, sdc] }` — empty means no OSD changes; `ceph_osd_zap=true` required before any device is wiped/added (cephadm path).
- **Deploys (cephadm):** cephadm bootstrap once on the first MON, remaining MONs via orchestrator, OSDs only on explicitly listed devices, replicated CRUSH size 3 / min_size 2. Idempotent; never overwrites `/etc/ceph/ceph.conf` (cephadm owns it); no secrets in output or history.

→ [Step 3b: cephadm guide](docs/step-3b-ceph-cephadm.md) — inventory, prep/deploy/verify commands, OSD device procedure, best practices (this repo's automated path).
→ [Step 3a: raw Docker guide](docs/step-3a-ceph-docker.md) — raw `docker run` containers, explicit device mapping, MON quorum 3, JBOD no RAID, no co-location.

### Later steps

Infrastructure layers added step by step on the same model: role prep → checks → user-versioned deploy → documented use.

## Playbook usage
<!-- Section: Playbook usage -->

All commands run **from the Operation Server** (`/workspace/ansible`) as root or a sudoer user (`become: yes` in every playbook). Add `--vault-password-file /workspace/.vault_pass` **only** if you enabled vault (`USE_VAULT=yes`); otherwise no flag. Verify first with `--check --diff` where shown.

> **You must scope every run.** Every playbook declares `hosts: all` on purpose — one playbook serves any host. That means **you** choose the target at run time with `-l <host>` or `-l <group>` (inventory name from `inventory.yml`), or by editing the `hosts:` line before running. Without `-l`, the playbook runs on **every host in inventory, including the Operation Server itself** (`ansible_connection: local`). Always scope target-host playbooks, e.g. `-l art-01` or `-l artifact_repository` (see [Inventory and host roles](#inventory-and-host-roles)).

| Playbook | When to run | Command |
|----------|-------------|---------|
| `ops/bootstrap-op-server.sh` | Once, on fresh Operation Server VM (as root) | `sudo su - && bash ops/bootstrap-op-server.sh` |
| `ops/ansible/os-prep-common.yml` | Step 0, Operation Server itself (common prep only) | `ansible-playbook -i inventory.yml -l op-server ops/ansible/os-prep-common.yml` |
| `ops/ansible/os-prep-container-runtime.yml` | Any container host, before Compose deploys (**installs** Docker/Podman + Compose; runtime-only, no common import) | `ansible-playbook -i inventory.yml -l <host> ops/ansible/os-prep-container-runtime.yml -e container_runtime=docker\|podman` |
| `ops/ansible/os-prep-artifact-repository.yml` | Step 1 target host (common → runtime infra → artifact role) | `ansible-playbook -i inventory.yml -l <artifact-host> ops/ansible/os-prep-artifact-repository.yml` |
| `ops/ansible/deploy-artifact-repository.yml` | Step 1 deploy on prepared target (`-l <host>`; prompts manager+version) | `ansible-playbook -i inventory.yml -l <artifact-host> ops/ansible/deploy-artifact-repository.yml -e artifact_manager=harbor\|nexus\|skip` |
| `ops/ansible/os-prep-external-load-balancer.yml` | Step 2 LB hosts (common → HAProxy/Keepalived packages + sysctl) | `ansible-playbook -i inventory.yml -l external_load_balancer ops/ansible/os-prep-external-load-balancer.yml` |
| `ops/ansible/deploy-external-load-balancer.yml` | Step 2 HAProxy + two VRRP VIPs (`-l external_load_balancer`; VIPs required) | `ansible-playbook -i inventory.yml -l external_load_balancer ops/ansible/deploy-external-load-balancer.yml -e lb_vip_1=192.0.2.10 -e lb_vip_2=192.0.2.11` |
| `ops/ansible/os-prep-ceph.yml` | Step 3 Ceph targets (common → Ceph repo + cephadm + ceph-common + lvm2 → role sysctl; run after `os-prep-container-runtime.yml`, order common → runtime → ceph; preflight asserts `container_runtime` is `docker`|`podman`) | `ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' ops/ansible/os-prep-ceph.yml -e container_runtime=docker\|podman` |
| `ops/ansible/deploy-ceph.yml` | Step 3 Ceph deploy: cephadm bootstrap + MON/OSD orchestration (`-l 'ceph_mon:ceph_osd'`; devices via -e) | `ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' ops/ansible/deploy-ceph.yml -e ceph_osd_devices='{osd-01:[sdb,sdc]}' -e ceph_osd_zap=true` |

Shared building blocks (not run directly on targets): `ops/ansible/new-host-setup.yml` (include via `os_prep_new_host_setup`). `os-prep-common.yml` runs directly only on the Operation Server (Step 0); on targets it is imported by wrappers.

## Host preparation order

Every host is prepared in the same dependency order — pick by **host type**, not by playbook name. All commands run from the Operation Server; always scope with `-l <host>|<group>`.

| Host | Run in this order | Runtime installed? |
|------|-------------------|--------------------|
| **Operation Server** (Step 0, control node) | 1. `ops/bootstrap-op-server.sh` (as root, on the VM itself) → 2. `ops/ansible/os-prep-common.yml -l op-server` (common prep only) | **No** — by design. Bootstrap installs no Docker/Podman. |
| **Artifact-repository target** (Step 1) | 1. `ops/ansible/os-prep-artifact-repository.yml -l <host>` (= common → runtime → role, one command) → 2. `ops/ansible/deploy-artifact-repository.yml -l <host>` (Harbor/Nexus/skip) | **Yes** — step 1 imports `os-prep-container-runtime.yml`, which installs Docker/Podman packages + Compose and renders daemon/registries config. |
| **External load balancer** (Step 2) | 1. `ops/ansible/os-prep-external-load-balancer.yml -l external_load_balancer` (= common → HAProxy/Keepalived + role sysctl) → 2. `ops/ansible/deploy-external-load-balancer.yml -l external_load_balancer` | **No** — HAProxy/Keepalived are OS services. |
| **Ceph target** (Step 3) | 1. `ops/ansible/os-prep-common.yml -l 'ceph_mon:ceph_osd'` (baseline, re-imported by os-prep-ceph.yml) → 2. `ops/ansible/os-prep-container-runtime.yml -l 'ceph_mon:ceph_osd' -e container_runtime=docker\|podman` (container engine cephadm/raw Docker daemons use) → 3. `ops/ansible/os-prep-ceph.yml -l 'ceph_mon:ceph_osd' -e container_runtime=docker\|podman` (Ceph repo + cephadm + role sysctl; preflight asserts `container_runtime` set) → 4. deploy (`deploy-ceph.yml` cephadm, or raw `docker run` per the raw Docker guide) | **Yes** — Docker or Podman per `container_runtime`; cephadm manages the Ceph containers on top. |
| **Any other container host** (future roles) | 1. `ops/ansible/os-prep-common.yml -l <host>` (common baseline) → 2. `ops/ansible/os-prep-container-runtime.yml -l <host> -e container_runtime=docker\|podman` (**installs** runtime) → 3. role wrapper / deploy playbook for that role | **Yes** — runtime is installed by the runtime playbook. |

Rule: **if a role needs containers, its wrapper must import `os-prep-container-runtime.yml` before the role's deploy playbook runs** (common → runtime → role → deploy). Deploy playbooks never install Docker/Podman ad hoc — they only check `docker/podman --version` (prep command in `docs/container-runtime.md` / examples). For a proxy-only host (e.g. Squid via OS packages), no runtime is needed — but this repo does not automate that; see Step 1 note.

## Inventory and host roles
<!-- Section: Inventory and host roles -->

Inventory (`inventory.yml` at repo root, cloned to `/workspace/ansible/inventory.yml` on the Operation Server) is the only place that answers two questions: **which hosts exist** and **what role each host plays**. Playbooks never guess these — they run `hosts: all` and you scope with `-l`, and role wrappers hardcode `role_name` per play.

### Add a host

1. Add the host under the group for its role (see table below). Set `ansible_host` to its IP/DNS, `ansible_user` to `root` or a sudoer user.
2. If using a sudoer (non-root) user, no extra setting is needed beyond `ansible_user`: every playbook sets `become: yes`, so passwordless (or prompted) sudo escalation is the only requirement. Key/password auth itself stays your responsibility.
3. Distribute the Operation Server root key (`/root/.ssh/id_ed25519.pub`, printed by bootstrap) into that user's `~/.ssh/authorized_keys` — or for `root`, `/root/.ssh/authorized_keys`.
4. Verify reachability before any playbook run:

```bash
ansible -i inventory.yml all -m ping
ansible -i inventory.yml '<host>' -m setup -a 'filter=ansible_os_family'
```

### Groups = roles

| Inventory group | Host role | Wrapper playbook | Role name | Data on that host |
|-----------------|-----------|------------------|-----------|-------------------|
| `operation_server` | Operation Server (control node, Step 0) | `ops/ansible/os-prep-common.yml` (common only) | *(none — common prep)* | `/workspace/ansible/` (guide + playbooks only) |
| `artifact_repository` | Artifact Repository Manager target (Step 1) | `ops/ansible/os-prep-artifact-repository.yml`, then `deploy-artifact-repository.yml` | `artifact-repository` | `/workspace/projects/<manager>/` |
| `external_load_balancer` | HAProxy + Keepalived pair (Step 2) | `ops/ansible/os-prep-external-load-balancer.yml`, then `deploy-external-load-balancer.yml` | `external-load-balancer` | `/etc/haproxy/`, `/etc/keepalived/` |
| `ceph_mon` | Ceph MON (cephadm bootstrap + mons) | `os-prep-container-runtime.yml`, then `os-prep-ceph.yml`, then `deploy-ceph.yml` | `ceph` | `/etc/ceph/` |
| `ceph_osd` | Ceph OSD (BlueStore disks, explicit devices) | `os-prep-container-runtime.yml`, then `os-prep-ceph.yml`, then `deploy-ceph.yml` | `ceph` | Listed OSD devices (per `ceph_osd_devices`) |

Roles are not arbitrary labels. A role is defined by three aligned artifacts — all must agree:

1. **Wrapper** `ops/ansible/os-prep-<role>.yml` — imports `os-prep-common.yml` first, then adds role extras; sets `role_name: <role>`.
2. **Vars** split by scope in `ops/ansible/vars/` (`common.yml` baseline + role maps, `runtime.yml`, `artifact.yml`, `harbor.yml`, `nexus.yml`, `load-balancer.yml`) — `os_prep_role_packages[<role>]` and `os_prep_role_services_enable[<role>]` live in `common.yml` (both keyed by the exact `role_name`). Each playbook loads only the files it needs.
3. **Sysctl** `ops/ansible/sysctl/<role>.yml` — loaded only by that role's wrapper; common prep applies no sysctl.

Container runtime is **not** a role: `os-prep-container-runtime.yml` is infrastructure imported by role wrappers (common → runtime → role), so an artifact-repository host is still role `artifact-repository` even though it runs Docker/Podman.

### Run by host or role

```bash
# One host by inventory name
ansible-playbook -i inventory.yml -l art-01 ops/ansible/os-prep-artifact-repository.yml

# Whole role group (every host in that group)
ansible-playbook -i inventory.yml -l artifact_repository ops/ansible/os-prep-artifact-repository.yml

# Deploy scoped to one host (manager prompt, or preset manager/version)
ansible-playbook -i inventory.yml -l art-01 ops/ansible/deploy-artifact-repository.yml
ansible-playbook -i inventory.yml -l art-01 ops/ansible/deploy-artifact-repository.yml \
  -e artifact_manager=harbor -e harbor_version=latest \
  -e artifact_admin_password=... -e harbor_db_password=...

# Ad-hoc role onboarding without a wrapper (generic path via new-host-setup.yml)
ansible-playbook -i inventory.yml -l '<host>' ops/ansible/os-prep-common.yml \
  -e os_prep_new_host_setup=true -e os_prep_new_host_role=artifact-repository
```

Never use `-l` with a pattern that also matches the Operation Server for target-host playbooks — `operation_server` uses `ansible_connection: local`, so an unscoped run would prepare the control node itself.

### Example `inventory.yml`

```yaml
all:
  children:
    operation_server:
      hosts:
        op-server:
          ansible_host: 127.0.0.1
          ansible_connection: local
    artifact_repository:
      vars:
        ansible_user: root          # or a sudoer user (playbooks set become: yes)
      hosts:
        art-01:
          ansible_host: 10.0.0.30
```

## Supported operating systems
<!-- Section: Supported operating systems -->

Any Debian-family (`apt`) or RedHat-family (`dnf`) release — code branches only on `ansible_os_family`. Full list, current majors, and known exclusions:

→ [Supported operating systems](docs/supported-os.md)

## Support
<!-- Section: Support -->

Open an issue on GitHub for bugs or feature requests.
Last updated: 2026-12-23
