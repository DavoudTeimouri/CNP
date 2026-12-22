# Step 3: Ceph (separate MON and OSD nodes, cephadm)

Ceph Squid (v19) deployed with cephadm on separated MON and OSD hosts: odd-count MON quorum (>= 3), OSD hosts consume explicitly listed devices only (JBOD, never auto-zap, never all-available-devices), CRUSH replicated size 3 / min_size 2, telemetry off, dashboard off by default.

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
- OSD hosts join via `ceph orch host add ... --labels osd`; BlueStore OSDs are created only on explicitly listed devices (`ceph orch daemon add osd <host>:/dev/sdb` — one invocation per device).
- No co-location: MON and OSD groups are disjoint; a host is never in both.
- Container runtime (Docker|Podman via `os-prep-container-runtime.yml`) is prepped on every Ceph host **before** `os-prep-ceph.yml` (order: common → container-runtime → ceph); cephadm then pulls and runs the Ceph containers itself.

## Requirements

1. Operation Server ready (Step 0), Ansible playbooks cloned at `/workspace/ansible`.
2. Target hosts: 3+ MON hosts (odd count) and 2+ OSD hosts, all reachable from the Operation Server as root (cephadm bootstraps with root SSH).
3. `ansible_host` for every Ceph host must be an **IP address** (cephadm/orchestrator addressing).
4. Disjoint inventory groups `ceph_mon` and `ceph_osd` (enforced by os-prep and deploy).
5. OS packages/repositories reachable (os-prep-ceph.yml verifies the Ceph Squid repo before configuring it).
6. Container runtime (Docker or Podman) prepped on every Ceph host by `os-prep-container-runtime.yml` **before** `os-prep-ceph.yml` — cephadm pulls Ceph images with it.
7. One dedicated disk per OSD device (JBOD; no RAID0/RAID5 across OSD devices), no swap on Ceph hosts.
8. At least 3 OSD devices when `ceph_osd_devices` is non-empty — deploy refuses fewer (replicated size 3 / min_size 2).
9. Take VM snapshots/backups before the first deploy run on any target.
10. `deploy-ceph.yml` distributes cephadm's cluster SSH public key (`/etc/ceph/ceph.pub`, created at bootstrap) to all Ceph hosts so cephadm can reach them — root SSH on targets is required. This is NOT the root `id_rsa.pub`; cephadm generates its own keypair.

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
| `ceph_public_network` | `10.0.2.0/24` | Public subnet hint (documented only; playbooks render nothing into `/etc/ceph/ceph.conf` — cephadm owns it) |
| `ceph_cluster_network` | `10.0.3.0/24` | Cluster subnet hint (documented only; playbooks render nothing into `/etc/ceph/ceph.conf`) |
| `ceph_mon_ips` | `""` | MON addresses for raw-Docker `mon_host` / initial quorum (cephadm path pulls its own images via `--registry-url quay.io`) |
| `ceph_mon_names` | `""` | MON initial members for the raw Docker path |
| `ceph_image` | `ceph/ceph:v19` | Container image for raw Docker `ceph-mon`/`ceph-mgr`/`ceph-osd` containers |
| `container_runtime` | set with `-e` (no default) | Container engine cephadm uses for image pulls (`docker`|`podman`); `os-prep-ceph.yml` preflight fails unless set (`-e container_runtime=docker`). Prepped before `os-prep-ceph.yml`. |
| `ceph_dashboard_enabled` | `false` | Dashboard off by default (`--skip-dashboard`) |
| `ceph_dashboard_password` | `` | Required via `-e`/vault only when dashboard enabled (never stored in repo) |
| `os_prep_config_overwrite` | `prompt` | `yes`/`no`/`prompt`; validated by common prep only — playbooks never write `/etc/ceph/ceph.conf` (cephadm owns it), so the flag is a no-op for Ceph deploy |

`container_runtime` (`docker`|`podman`, set with `-e`) is prepped on Ceph hosts **before** `os-prep-ceph.yml` via `os-prep-container-runtime.yml` — cephadm uses it to pull images and manages the Ceph containers itself. `deploy-ceph.yml` consumes no `container_runtime` variables itself.

## Prepare the hosts

Prep order: common → container-runtime → ceph. `os-prep-ceph.yml` imports common prep, adds Ceph repos (+ keyring), installs cephadm + ceph-common + lvm2, applies `sysctl/ceph.yml` (aio-max-nr, socket buffers), and verifies binaries. The container runtime is prepped separately before it — `os-prep-ceph.yml` never imports `os-prep-container-runtime.yml` and vice versa.

```bash
# Prep order: common -> container-runtime -> ceph
# From the Operation Server, scope the whole Ceph footprint:
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-common.yml
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-container-runtime.yml -e container_runtime=docker   # or podman
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-ceph.yml -e container_runtime=docker   # or podman; preflight asserts this; imports common itself
```

asserts: >= 3 MONs (ceph_mon_min), >= 2 OSD hosts, disjoint groups, supported Debian release, reachable Ceph repo URL, and `container_runtime` in {docker, podman} — it stops before changing anything if a check fails.

Common prep applies its baseline (chrony, optional updates, base packages, service hygiene, swap off, SELinux off on RedHat, read-only SSH report).

## Deploy

Preview first (no writes to live configs):

```bash
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/deploy-ceph.yml --check --diff
```

Real run (`/etc/ceph/ceph.conf` is created and owned by cephadm bootstrap; this playbook never overwrites it):

```bash
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/deploy-ceph.yml \
  -e ceph_osd_devices='{osd-01:[sdb,sdc],osd-02:[sdb]}' \
  -e ceph_osd_zap=true
```

The playbook:

1. Asserts scope (only `ceph_mon`/`ceph_osd` hosts), group layout (MON >= 3, disjoint groups), IP-valued `ansible_host`, bare device names — before any change.
2. Refuses to touch OSD devices unless `ceph_osd_zap=true` (explicit opt-in per run).
3. Bootstraps cephadm once on the first MON (`cephadm bootstrap --mon-ip <IP> --registry-url quay.io --skip-dashboard --allow-fqdn-hostname`); skipped when `/etc/ceph/ceph.conf` already exists (idempotent).
4. Adds missing MON hosts to the orchestrator (`ceph orch host add ... --labels mon`) and applies MON placement across all MONs.
5. Adds missing OSD hosts (`--labels osd`).
6. OSD devices: zaps listed devices only when `ceph_osd_zap=true` (`ceph orch device zap <host> /dev/<dev> --force`), then `ceph orch daemon add osd <host>:/dev/<dev>` per device — never auto-zap, never `all-available-devices`. Before any zap, the playbook queries `ceph orch device ls` and **refuses to zap any listed device not reported `available`** (i.e. in-use or unknown). Hosts not in `ceph_osd_devices` get no OSD changes.
7. CRUSH: sets `osd_pool_default_size=3` / `osd_pool_default_min_size=2`, creates replicated `rbd` pool with size 3 / min_size 2 when missing.
8. Disables telemetry (`ceph telemetry off`). Dashboard stays off unless `ceph_dashboard_enabled=true` (password via `-e`/vault; `no_log` on credential tasks — no secrets in output or history).
9. `/etc/ceph/ceph.conf`: untouched — cephadm owns it (created at bootstrap); these playbooks never write or overwrite it. Re-run safe.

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

Expected self-check output:

```
[WARNING]: ... (inventory has unhosted vars only — normal for example inventory)
playbook ... syntax OK (for each playbook)
OK: 135 vars split once; N annotated failure suppressions (1–21)
# stale-variable grep prints nothing; intentional runtime preflight default() remains in deploy-ceph.yml
```

On the bootstrap MON host after deploy:

```bash
ceph -s
ceph orch host ls
ceph osd ls
ceph osd pool get rbd size
ceph osd pool get rbd min_size
ceph telemetry off
```

Expected: HEALTH_OK (once OSDs are in), 3 mons in quorum, one OSD per listed device, rbd size 3 / min_size 2, telemetry disabled.

## OSD device procedure (explicit list, never auto-zap)

1. Identify spare disks per OSD host: `lsblk` (no partitions, no filesystems, not in use).
2. List them bare in `ceph_osd_devices`, e.g. `-e ceph_osd_devices='{osd-01:[nvme0n1],osd-02:[nvme0n1]}'`.
> ⏱ First-deploy note: `ceph orch device ls` inventory is cached per host and may not yet enumerate devices on hosts just added to the orchestrator. The zap guard will refuse all listed devices until `available` appears — fail-safe, not a bug. Wait ~1-2 minutes, or run `ceph orch device ls --refresh` on the bootstrap host and re-check, before re-running deploy.
3. Run deploy with `-e ceph_osd_zap=true` **only** after confirming the devices are dispensable — `ceph orch device zap <host> /dev/<dev> --force` wipes partition tables/data.
4. `ceph_osd_zap=true` is required on every run with a non-empty `ceph_osd_devices` — the playbook's preflight refuses device changes otherwise (wipe or not).
5. To add a disk later: append it to `ceph_osd_devices`, keep `-e ceph_osd_zap=true` **only if that device is blank/unused**, re-run deploy scoped to the OSD group. ⚠️ Any listed device not reported `available` by `ceph orch device ls` (e.g. one that already holds an OSD) now **fails the play before any zap** — remove such devices from `ceph_osd_devices` before re-running. Do NOT leave `ceph_osd_zap=true` set blindly on re-runs: the guard prevents data loss, but listing already-used devices will halt the run.
6. Never remove a device from the list expecting data evacuation — that is a manual `ceph osd destroy` / `ceph orch osd rm` operation outside this playbook.

## Best practices

- **3+ MONs, odd count** (quorum); never co-locate MONs and OSDs (disjoint inventory groups, enforced).
- **Dedicated OSD disks, JBOD, no RAID** across OSD devices; one BlueStore OSD per device.
- **No swap** on Ceph hosts (common prep swaps off); `ceph_public_network`/`ceph_cluster_network` (defaults `10.0.2.0/24`, `10.0.3.0/24`) are subnet hints — ceph.conf is cephadm-owned; playbooks never write it.
- **Explicit device lists only** — no `ceph orch apply osd all-available-devices`, no auto-zap; `ceph_osd_zap=true` is a per-run opt-in.
- **Telemetry off**; dashboard off by default, credentials only via `-e`/vault with `no_log`.
- **CRUSH replicated size 3 / min_size 2** (tolerates one failure, writes need two).
- **Snapshot/backup targets first**; run `--check --diff` before the first real run.

## Files, backups, and troubleshooting

- `/etc/ceph/ceph.conf`, `/etc/ceph/cephadm.conf` — owned by cephadm; these playbooks never write them (`ceph.conf` is created by `cephadm bootstrap`, managed by cephadm thereafter).
- OSD data lives on the listed devices under `/var/lib/ceph/...` (managed by cephadm containers).
- Revert a ceph.conf change: cephadm/ceph.conf edits are outside this playbook — restore from your own backup and retry.
- `ceph orch device zap` in Squid has **no** active-OSD guard (the `osd_id_list` check is dead code in `zap_device`) — it wipes whatever you point it at. The playbook compensates: it refuses to zap any listed device not reported `available` by `ceph orch device ls` (fail-before-zap, no silent data loss). Remove an OSD first (`ceph orch osd rm`, `ceph osd purge`) outside this playbook, and drop its device from `ceph_osd_devices`.
- Orchestrator commands run on the bootstrap host; if a host add fails with "already exists", the playbook's pre-check makes it a no-op.
- This step creates no project data directory under `/workspace/projects` (Ceph is container-managed by cephadm); state lives on the Ceph hosts themselves.
