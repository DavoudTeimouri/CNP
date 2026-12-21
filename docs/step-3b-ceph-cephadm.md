# Step 3b: Ceph with cephadm (separate MON and OSD nodes)

Ceph Squid (v19) deployed with cephadm on separated MON and OSD hosts: odd-count MON quorum (>= 3), OSD hosts consume explicitly listed devices only (JBOD, never auto-zap), CRUSH replicated size 3 / min_size 2, telemetry off, dashboard off by default. cephadm pulls and runs its own containers and needs a host container engine (Docker or Podman, prepped with `os-prep-container-runtime.yml`) for image pulls. Automated by `os-prep-container-runtime.yml` + `os-prep-ceph.yml` + `ops/ansible/deploy-ceph.yml` from the Operation Server — prep order common -> container-runtime -> ceph.

## Architecture

```text
                         clients (S3/RBD/NFS via application layer)
                                      │
                          ┌───────────┴───────────┐
                          │                       │
                    MON quorum (3, odd)       OSD nodes (JBOD disks)
                 mon-01 · mon-02 · mon-03   osd-01 [sdb,sdc] · osd-02 [sdb]
                          │                       │
                          └───────────┬───────────┘
                                      │
                              cephadm orchestrator (bootstrap host = mon-01)
                              containers run on MON and OSD hosts themselves
```

- **cephadm bootstrap** runs once on the first MON host (`mon-01`). It generates `/etc/ceph/ceph.conf` + `cephadm.conf` and starts MON/mgr containers.
- Remaining MONs join via `ceph orch host add ... --labels mon` + `ceph orch apply mon`.
- OSD hosts join via `ceph orch host add ... --labels osd`; BlueStore OSDs are created only on explicitly listed devices (`ceph orch apply osd <host> --devices /dev/sdb,/dev/sdc`).
- No co-location: MON and OSD groups are disjoint; a host is never in both.
- Container runtime (Docker|Podman via `os-prep-container-runtime.yml`) is prepped on every Ceph host **before** `os-prep-ceph.yml` (order: common -> container-runtime -> ceph); cephadm then pulls and runs the Ceph containers itself.

## Requirements

1. Operation Server ready (Step 0), Ansible playbooks cloned at `/workspace/ansible`.
2. Target hosts: 3+ MON hosts (odd count) and 2+ OSD hosts, all reachable from the Operation Server as root (cephadm bootstraps with root SSH).
3. `ansible_host` for every Ceph host must be an **IP address** (cephadm/orchestrator addressing).
4. Disjoint inventory groups `ceph_mon` and `ceph_osd` (enforced by os-prep and deploy).
5. OS packages/repositories reachable (os-prep-ceph.yml verifies the Ceph Squid repo before configuring it).
6. One dedicated disk per OSD device (JBOD; no RAID0/RAID5 across OSD devices), no swap on Ceph hosts.
7. Take VM snapshots/backups before the first deploy run on any target.

## Inventory example

```yaml
all:
  children:
    ceph_mon:
      vars:
        ansible_user: root
      hosts:
        mon-01:
          ansible_host: 10.0.2.31   # cephadm bootstrap host (first MON)
        mon-02:
          ansible_host: 10.0.2.32
        mon-03:
          ansible_host: 10.0.2.33
    ceph_osd:
      vars:
        ansible_user: root
      hosts:
        osd-01:
          ansible_host: 10.0.2.41   # devices: sdb, sdc
        osd-02:
          ansible_host: 10.0.2.42   # device: sdb
```

Group order determines `ceph_bootstrap_host` default (`ceph_mon[0]`). Override with `-e ceph_bootstrap_host=mon-02`.

## Inputs

Set in `ops/ansible/vars/ceph.yml`, inventory/group vars, or `-e`:

| Variable | Default | Purpose |
|----------|---------|---------|
| `ceph_release` | `19` | Ceph major release (Squid) |
| `ceph_repo_base` | `https://download.ceph.com` | Squid repo base (internal mirror OK) |
| `ceph_repo_key_url` | `https://download.ceph.com/keys/release.asc` | Repo GPG key |
| `ceph_mon_group` / `ceph_osd_group` | `ceph_mon` / `ceph_osd` | Inventory group names (keep in sync with inventory.yml) |
| `ceph_mon_min` | `3` | Minimum MON count |
| `ceph_bootstrap_host` | `ceph_mon[0]` | Host that runs cephadm bootstrap |
| `ceph_osd_devices` | `{}` | Explicit devices per OSD host, e.g. `{osd-01:[sdb,sdc]}`. Empty = no OSD changes |
| `ceph_osd_zap` | `false` | **Required to be `true` before any device is wiped/added.** Never set automatically |
| `ceph_dashboard_enabled` | `false` | Dashboard off by default (`--skip-dashboard`) |
| `ceph_dashboard_password` | `` | Required via `-e`/vault only when dashboard enabled (never stored in repo) |
| `os_prep_config_overwrite` | `prompt` | `yes`/`no`/`prompt` before overwriting `/etc/ceph/ceph.conf` |

`container_runtime` (docker|podman, set with `-e`) is prepped on Ceph hosts before `os-prep-ceph.yml` — cephadm uses it to pull images; cephadm manages the Ceph containers themselves.

## Prepare the hosts

Run the Ceph role wrapper on the whole Ceph scope. It imports common prep, adds Ceph repos (+ keyring), installs cephadm + ceph-common, applies `sysctl/ceph.yml` (aio-max-nr, socket buffers), and verifies binaries:

```bash
# Prep order: common -> container-runtime -> ceph
# From the Operation Server, scope the whole Ceph footprint:
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-common.yml
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-container-runtime.yml -e container_runtime=docker   # or podman
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-ceph.yml   # imports common itself; Ceph repo + cephadm + ceph-common + role sysctl

The three playbooks are separate and non-duplicating: `os-prep-ceph.yml` never imports `os-prep-container-runtime.yml` and vice versa. `os-prep-ceph.yml` imports `os-prep-common.yml` first, so effective order is common -> container-runtime -> ceph.
```

What `os-prep-ceph.yml` does, in order:

1. Imports `os-prep-common.yml` (common baseline: chrony, base packages, swap off, SELinux off on RedHat, service hygiene, SSH compatibility report — **no sysctl**).
2. Asserts host is in a Ceph group, groups satisfy layout rules (>= 3 MONs, >= 2 OSD hosts, disjoint groups), and Debian release is bookworm/noble/jammy.
3. Verifies the Ceph Squid repository URL is reachable (Debian and RedHat variants) **before** configuring it — stops before changing anything if unreachable.
4. Installs the Ceph apt keyring / yum repo, then `cephadm` + `ceph-common` (+ `container-selinux` on RedHat).
5. Applies role sysctl from `sysctl/ceph.yml` (`fs.aio-max-nr`, socket buffers).
6. Verifies binaries: `cephadm --version`, `ceph --version`.

No container-runtime work: `os-prep-ceph.yml` never imports `os-prep-container-runtime.yml` and defines no `container_*` vars — cephadm manages containers itself.

asserts: >= 3 MONs (ceph_mon_min), >= 2 OSD hosts, disjoint groups, supported Debian release, and reachable Ceph repo URL — it stops before changing anything if a check fails.

Common prep applies its baseline (chrony, optional updates, base packages, service hygiene, swap off, SELinux off on RedHat, read-only SSH report).

## Deploy

Preview first (no writes to live configs):

```bash
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/deploy-ceph.yml --check --diff
```

Real run (existing `/etc/ceph/ceph.conf` prompts before overwrite unless `os_prep_config_overwrite=yes`):

```bash
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/deploy-ceph.yml \
  -e ceph_osd_devices='{osd-01:[sdb,sdc],osd-02:[sdb]}' \
  -e ceph_osd_zap=true \
  -e os_prep_config_overwrite=yes
```

The playbook:

1. Asserts scope (only `ceph_mon`/`ceph_osd` hosts), group layout (MON >= 3, disjoint groups), IP-valued `ansible_host`, bare device names, and valid overwrite mode — before any change.
2. Refuses to touch OSD devices unless `ceph_osd_zap=true` (explicit opt-in per run).
3. Bootstraps cephadm once on the first MON (`cephadm bootstrap --mon-ip <IP> --registry-url quay.io --skip-dashboard`); skipped when `/etc/ceph/ceph.conf` already exists (idempotent).
4. Adds missing MON hosts to the orchestrator (`ceph orch host add ... --labels mon`) and applies MON placement across all MONs.
5. Adds missing OSD hosts (`--labels osd`).
6. OSD devices: zaps listed devices only when `ceph_osd_zap=true`, then `ceph orch apply osd <host> --devices /dev/<dev>,...` per host — never auto-zap, never `all-available-devices`. Hosts not in `ceph_osd_devices` get no OSD changes.
7. CRUSH: sets `osd_pool_default_size=3` / `osd_pool_default_min_size=2`, creates replicated `rbd` pool with size 3 / min_size 2 when missing.
8. Disables telemetry (`ceph telemetry off`). Dashboard stays off unless `ceph_dashboard_enabled=true` (password via `-e`/vault; `no_log` on credential tasks — no secrets in output or history).
9. `/etc/ceph/ceph.conf`: overwrite-gated render → candidate file → `ceph-conf --show-config` validation → atomic install with timestamped backup → candidate removed. Re-run safe.

## Verify

Repository self-check (no target hosts needed):

```bash
# every playbook parses
for p in ops/ansible/deploy-ceph.yml ops/ansible/os-prep-ceph.yml \
         ops/ansible/os-prep-container-runtime.yml \
         ops/ansible/deploy-artifact-repository.yml ops/ansible/deploy-external-load-balancer.yml; do
  ansible-playbook -i inventory.yml --syntax-check "$p"
done
# var split: each key once, failed_when:false only annotated probes
python3 ops/ansible/vars-failure-policy-check.py
# no leftover container_runtime defaults or secretkey refs in the Ceph playbook
grep -n "container_runtime | default" ops/ansible/deploy-ceph.yml || true
grep -n "secretkey" ops/ansible/deploy-ceph.yml || true
# shell syntax of bootstrap
bash -n ops/bootstrap-op-server.sh
```

On the bootstrap MON host after deploy:

```bash
ceph -s
ceph orch host ls
ceph osd tree
ceph osd ls
ceph osd pool get rbd size
ceph osd pool get rbd min_size
ceph telemetry off
```

Expected: HEALTH_OK (once OSDs are in), 3 mons in quorum, one OSD per listed device, `ceph orch host ls` lists all MON + OSD hosts with their labels, rbd size 3 / min_size 2, telemetry disabled.

## OSD device procedure (explicit list, never auto-zap)

1. Identify spare disks per OSD host: `lsblk` (no partitions, no filesystems, not in use).
2. List them bare in `ceph_osd_devices`, e.g. `-e ceph_osd_devices='{osd-01:[nvme0n1],osd-02:[nvme0n1]}'`.
3. Run deploy with `-e ceph_osd_zap=true` **only** after confirming the devices are dispensable — `ceph orch device zap --force` wipes partition tables/data.
4. Re-run without `ceph_osd_zap` to add OSDs on already-zapped empty devices; `ceph orch apply osd` is idempotent for the same device list.
5. To add a disk later: append it to `ceph_osd_devices`, set `ceph_osd_zap=true` if it needs wiping, re-run deploy scoped to the OSD group.
6. Never remove a device from the list expecting data evacuation — that is a manual `ceph osd destroy` / `ceph orch osd rm` operation outside this playbook.

## Best practices

- **3+ MONs, odd count** (quorum); never co-locate MONs and OSDs (disjoint inventory groups, enforced).
- **Dedicated OSD disks, JBOD, no RAID** across OSD devices; one BlueStore OSD per device.
- **No swap** on Ceph hosts (common prep swaps off); separate `public_network`/`cluster_network` hinted in the rendered `ceph.conf` (uncomment for your subnet).
- **Explicit device lists only** — no `ceph orch apply osd all-available-devices`, no auto-zap; `ceph_osd_zap=true` is a per-run opt-in.
- **Telemetry off**; dashboard off by default, credentials only via `-e`/vault with `no_log`.
- **CRUSH replicated size 3 / min_size 2** (tolerates one failure, writes need two).
- **Snapshot/backup targets first**; run `--check --diff` before the first real run.

## Files, backups, and troubleshooting

- `/etc/ceph/ceph.conf`, `/etc/ceph/cephadm.conf` — owned by cephadm; edits go through the overwrite-gated candidate flow (timestamped `.bak` backups on replace).
- OSD data lives on the listed devices under `/var/lib/ceph/...` (managed by cephadm containers).
- Revert a ceph.conf change: restore the timestamped backup (e.g. `ceph.conf.2025...`) and retry.
- `ceph orch device zap` refuses devices in use by an active OSD — remove the OSD first (`ceph osd destroy`, `ceph orch osd rm`) outside this playbook.
- Orchestrator commands run on the bootstrap host; if a host add fails with "already exists", the playbook's pre-check makes it a no-op.
- This step creates no project data directory under `/workspace/projects` (Ceph is container-managed by cephadm); state lives on the Ceph hosts themselves.
```
