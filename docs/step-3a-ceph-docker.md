# Step 3a: Ceph with raw Docker containers (separate MON and OSD nodes)

Ceph Squid (v19) run as raw Docker containers — `ceph-mon`, `ceph-mgr`, `ceph-osd` from the `ceph/ceph` image — on separated MON and OSD hosts. Odd-count MON quorum (3), OSD hosts consume explicitly mapped devices only (`--device /dev/sdb:/dev/sdb`), JBOD no RAID, no MON/OSD co-location. No cephadm: you start and wire the containers yourself with `docker run`/`docker exec`. This repo's `deploy-ceph.yml` is cephadm-only — the automated path is [Step 3b](step-3b-ceph-cephadm.md); use this guide only when you deliberately want raw Docker.

## Architecture

```text
                         clients (S3/RBD via application layer)
                                      │
                          ┌───────────┴───────────┐
                          │                       │
                    MON quorum (3, odd)       OSD nodes (JBOD, explicit device mapping)
                 mon-01 · mon-02 · mon-03   osd-01 [/dev/sdb,/dev/sdc] · osd-02 [/dev/sdb]
                          │                       │
                          └───────────┬───────────┘
                                      │
                          Docker host network / dedicated ceph network
                          containers run on MON and OSD hosts themselves
```

- Raw Docker containers only — no cephadm, no orchestrator, no `ceph orch host add`.
- MON and OSD groups are disjoint; a host runs either MON containers or OSD containers, never both.
- `os-prep-ceph.yml` installs `cephadm` + `ceph-common` on all Ceph targets; the raw Docker path installs them but never invokes cephadm orchestration — containers are started with plain `docker run`. Docker itself is prepared by `os-prep-container-runtime.yml` (infrastructure, not a role).

## Requirements

1. Operation Server ready (Step 0), playbooks cloned at `/workspace/ansible`.
2. Target hosts: 3+ MON hosts (odd count) and 2+ OSD hosts, reachable as root (Docker needs root or docker group).
3. `ansible_host` must be an IP for every Ceph host.
4. Disjoint inventory groups `ceph_mon` and `ceph_osd`.
5. One dedicated disk per OSD device (JBOD; no RAID0/RAID5 across OSD devices), no swap on Ceph hosts.
6. Docker prepared on every Ceph target before deploy (see Prepare). `docker info` must work.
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
          ansible_host: 10.0.2.31   # bootstrap MON (you initialize the cluster here)
        mon-02:
          ansible_host: 10.0.2.32
        mon-03:
          ansible_host: 10.0.2.33
    ceph_osd:
      vars:
        ansible_user: root
      hosts:
        osd-01:
          ansible_host: 10.0.2.41   # explicit devices: /dev/sdb, /dev/sdc
        osd-02:
          ansible_host: 10.0.2.42   # explicit device: /dev/sdb
```

Groups are disjoint and fixed — moving a host between groups is a re-install, not a config change.

## Inputs

Set per host with `-e` or in inventory/group vars:

| Variable | Example | Purpose |
|----------|---------|---------|
| `ceph_mon_ips` | `10.0.2.31,10.0.2.32,10.0.2.33` | MON addresses for `mon_host` / initial quorum |
| `ceph_mon_names` | `mon-01,mon-02,mon-03` | MON initial members |
| `ceph_public_network` | `10.0.2.0/24` | Public subnet (rendered into ceph.conf) |
| `ceph_cluster_network` | `10.0.3.0/24` | Cluster subnet (optional) |
| `ceph_osd_devices` | `{osd-01:[sdb,sdc],osd-02:[sdb]}` | Explicit OSD devices per host, bare names (joined with `/dev/`) |
| `ceph_image` | `ceph/ceph:v19` | Container image |
| `os_prep_config_overwrite` | `prompt` | `yes`/`no`/`prompt`; validated by common prep only — the raw Docker path renders `ceph.conf` manually, so the flag is a no-op here |

Defaults for `ceph_mon_ips`, `ceph_mon_names`, `ceph_public_network`, `ceph_cluster_network` and `ceph_image` are defined in `ops/ansible/vars/ceph.yml`; override with `-e` or in inventory/group vars. `ceph_mon_names`/`ceph_mon_ips` drive the manual `mon_initial_members` / `mon_host` lines below.

CRUSH defaults: `osd_pool_default_size = 3`, `osd_pool_default_min_size = 2` — set in rendered `ceph.conf`, never changed at runtime by this guide. Telemetry off; dashboard not started (raw Docker `ceph/ceph` does not run the dashboard module unless you explicitly enable it).

## Prepare the hosts

Prep order: common -> container-runtime -> ceph. Run from the Operation Server, scope the whole Ceph footprint:

```bash
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-common.yml
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-container-runtime.yml \
  -e container_runtime=docker
ansible-playbook -i inventory.yml -l 'ceph_mon:ceph_osd' \
  ops/ansible/os-prep-ceph.yml -e container_runtime=docker   # Ceph repo + cephadm + ceph-common + role sysctl; imports common itself
```

The three playbooks are separate and non-duplicating: `os-prep-ceph.yml` never imports `os-prep-container-runtime.yml` and vice versa. `os-prep-ceph.yml` adds the Ceph repo/keyring and installs `cephadm` + `ceph-common` (`ceph` CLI/orchestration tooling) on top of the runtime; the raw Docker path never invokes cephadm — containers are started by you, not by cephadm.

Verify runtime on every target:

```bash
ansible -i inventory.yml -l 'ceph_mon:ceph_osd' all -a 'docker --version'
ansible -i inventory.yml -l 'ceph_mon:ceph_osd' all -a 'docker info | head -5'
```

No `cephadm` orchestration here — raw Docker daemons are started by you. `os-prep-ceph.yml` is still run (it installs `cephadm` + `ceph-common`; the packages sit unused by the raw path) and it never imports `os-prep-container-runtime.yml`; the runtime playbook never imports `os-prep-ceph.yml` either: no duplication, no hidden coupling.

## Deploy — raw Docker containers

Run the commands below **on each target host** (via `ansible -a` or SSH). Replace placeholders (`<...>`) with your inventory values.

1. Docker network on every Ceph host:

```bash
docker network create ceph 2>/dev/null || true
```

2. Render `/etc/ceph/ceph.conf` on mon-01, copy to all MONs:

```ini
[global]
fsid = <uuidgen>
mon_initial_members = mon-01,mon-02,mon-03
mon_host = 10.0.2.31,10.0.2.32,10.0.2.33
public_network = 10.0.2.0/24
# cluster_network = 10.0.3.0/24
osd_pool_default_size = 3
osd_pool_default_min_size = 2
```

Back up any existing `/etc/ceph/ceph.conf` before rendering it manually — the raw Docker path has no automated overwrite gate (`os_prep_config_overwrite` is a no-op here).

3. Bootstrap MON quorum on mon-01 (first MON only); join mon-02 and mon-03 the same way:

```bash
docker run -d --name ceph-mon --net ceph --ip 10.0.2.31 \
  -v /etc/ceph:/etc/ceph -v /var/lib/ceph/mon-01:/var/lib/ceph/mon \
  --pid=host --ipc=host --restart unless-stopped \
  ceph/ceph:v19 mon --mkfs -i mon-01 --keyring /etc/ceph/ceph.mon.keyring
```

4. Start mgr on a MON host:

```bash
docker run -d --name ceph-mgr --net ceph \
  -v /etc/ceph:/etc/ceph -v /var/lib/ceph/mgr:/var/lib/ceph/mgr \
  --pid=host --ipc=host --restart unless-stopped \
  ceph/ceph:v19 mgr
```

5. OSDs — explicit device mapping only, one container per device:

```bash
# on osd-01, once per device:
docker run -d --name ceph-osd-sdb --net ceph \
  -v /etc/ceph:/etc/ceph -v /var/lib/ceph/osd-sdb:/var/lib/ceph/osd \
  --device /dev/sdb:/dev/sdb --pid=host --ipc=host --privileged --restart unless-stopped \
  ceph/ceph:v19 osd --mkfs /dev/sdb
```

Never map a whole disk pool or `/dev/sda` (OS drive). Empty `ceph_osd_devices` = no OSD containers started; there is no auto-zap and no "all available devices" in raw Docker — you choose each `--device`.

## Verify

From any MON host (or via `ansible -l mon-01 -a`):

```bash
docker exec ceph-mon ceph -s
docker exec ceph-mon ceph mon stat
docker exec ceph-mon ceph osd tree
docker exec ceph-mon ceph osd ls
docker exec ceph-mon ceph osd pool get rbd size
docker exec ceph-mon ceph osd pool get rbd min_size
docker exec ceph-mon ceph telemetry off
```

Expected: HEALTH_OK once OSDs are up, 3 mons in quorum, one OSD per mapped device, rbd size 3 / min_size 2, telemetry off.

`ceph orch host ls` requires a cephadm orchestrator — not present in raw Docker. Use `docker ps -a` (container inventory) and `docker exec ceph-mon ceph osd tree` (host/device inventory) instead.

## OSD device procedure (explicit mapping, never auto-zap)

1. Identify spare disks per OSD host: `lsblk` (no partitions, no filesystems, not mounted).
2. Map them with `--device /dev/<dev>:/dev/<dev>` in the OSD container; one container per device.
3. To zap/reuse a device: stop its OSD container, wipe with `ceph-volume lvm zap /dev/<dev>` (or `sgdisk --zap-all`) **before** the container claims it — raw Docker has no `ceph_osd_zap` gate; the gate is your manual confirmation.
4. To add a disk later: add `--device /dev/<new>:/dev/<new>` on that OSD host; re-map per `ceph_osd_devices`.
5. Never remove a device mapping expecting data evacuation — that is manual `ceph osd destroy` / `ceph orch osd rm` outside this guide.

## Best practices

- **3+ MONs, odd count** (quorum); never co-locate MON and OSD containers on the same host (separate inventory groups, separate hosts).
- **Dedicated OSD disks, JBOD, no RAID** across OSD devices; one BlueStore OSD container per device.
- **Explicit device mapping only** — never `--privileged` without `--device` scoping, never map the host OS disk.
- **CRUSH replicated size 3 / min_size 2**; telemetry off; dashboard not started by default.
- **Snapshot/backup targets first**; review every `docker run` change on the real host before the first run.
```
