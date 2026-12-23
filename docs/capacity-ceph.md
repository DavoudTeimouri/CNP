# Capacity Planning — Ceph (cephadm, separated MON/OSD)

<!-- Section: Ceph capacity -->

Step 3 deploys Ceph Squid (v19) via cephadm with separated MON and OSD hosts. Size for MON quorum, OSD disks, CRUSH replication, and PG count.

## 1. Inputs

| Variable | Meaning | Example |
|----------|---------|---------|
| `D` | OSD disks (one OSD per disk) | 12 |
| `R` | CRUSH replicated size (`osd_pool_default_size`) | 3 |
| `M` | `min_size` | 2 |
| `H_osd` | OSD hosts | 6 |
| `H_mon` | MON hosts | 3 |
| `raw_per_disk` | Raw capacity per disk (GiB) | 3,840 (3.84 TB NVMe) |
| `PG_target` | Target PGs per OSD | 100 |

## 2. Calculation steps

### Step 2.1 — Raw and usable capacity

```
Raw_GiB    = D × raw_per_disk
Usable_GiB = Raw_GiB / R            (replication factor R)
Usable_MB  = Usable_GiB × M / R     (effective with min_size M for writes)
```

With `R = 3`, usable is raw / 3. With `M = 2`, writes can proceed with 2 copies but full redundancy needs 3.

### Step 2.2 — MON hosts

- MON count: odd, ≥ 3.
- MONs store OSD map, PG map, and cephadm config. Disk: 50–200 GiB each (mostly OSD map history).
- Never co-locate MON and OSD on the same host (CNP design rule).

```
RAM_mon_GB   = 8 (fixed)
Disk_mon_GiB = 100
CPU_mon_vCPU = 2
```

### Step 2.3 — OSD hosts

One BlueStore OSD per disk. Never `all-available-devices` (CNP design: explicit device list only).

| Item | vCPU | RAM (GB) | Disk |
|------|------|----------|------|
| OS (host) | 2 | 4 | 100 |
| Ceph OSD daemon (per disk) | 1 | 4 | raw_per_disk |
| Ceph MON/MGR (if co-located — not recommended) | — | — | — |

OSD host RAM ceiling: Bluestore needs ~4 GB per OSD + 4 GB host base.

```
RAM_osd_host_GB = 4 + 4 × (disks_per_host)
```

### Step 2.4 — Placement Group (PG) count

```
total_pgs = (D × PG_target) / R
PG_total  = round up to nearest power of 2
PG_target_range = 50–200 per OSD
```

Example: `D = 12`, `R = 3`, `PG_target = 100` → `total_pgs = 12 × 100 / 3 = 400` → `PG_total = 512` (power of 2).

Check: `512 / 12 = 42.7 PGs per OSD` (within 50–200? slightly low; use 256 → 21 PGs/OSD too low). Recommended: choose `PG_total` so per-OSD PGs are 100–200.

### Step 2.4b — OSD count minimum

```
OSD_min = R            (need at least R hosts for replication)
OSD_recommended = R × 2   (for rebalancing headroom)
```

With `R = 3`: minimum 3 OSDs; recommended ≥ 6.

## 3. Formulas

```
Raw_GiB      = D × raw_per_disk
Usable_GiB   = Raw_GiB / R
PG_total     = 2^ceil(log2(D × PG_target / R))   (clamp 50–200 per OSD)
OSD_hosts    = ceil(D / disks_per_host)   (≥ 3, disjoint from MON)
MON_hosts    = 3 (odd)
CPU_osd_host = 2 + 1 × disks_per_host
RAM_osd_host = 4 + 4 × disks_per_host
Disk_osd_host = 100 + raw_per_disk × disks_per_host
Network      = 10 Gbps (OSD replication traffic), 25 Gbps for all-flash
```

## 4. Worked example

Inputs: `D = 12`, `raw_per_disk = 3,840 GiB`, `R = 3`, `M = 2`, `H_osd = 6` (2 disks/host), `H_mon = 3`.

- Raw: `12 × 3,840 = 46,080 GiB` → **45 TiB raw**
- Usable: `46,080 / 3 = 15,360 GiB` → **15 TiB usable**
- PGs: `12 × 100 / 3 = 400` → `512` (power of 2) → `512 / 12 ≈ 43 PGs/OSD` (acceptable; target 100–200 → consider `PG_total = 1024` → 85 PGs/OSD, closer)
- CPU per OSD host: `2 + 1 × 2 = 4 vCPU`
- RAM per OSD host: `4 + 4 × 2 = 12 GB`
- Disk per OSD host: `100 + 3,840 × 2 = 7,780 GiB` → **~8 TiB**
- MON: 3 hosts × (2 vCPU, 8 GB RAM, 100 GiB disk)
- Network: **10 Gbps** minimum between OSD hosts

## 5. Maximums

| Parameter | Maximum | Notes |
|-----------|---------|-------|
| MON hosts | 9 (odd) | 3 recommended |
| OSD disks per cluster | thousands | 1 OSD per disk |
| OSDs per host | limited by disk slots | 1 OSD per disk (CNP rule) |
| PGs per OSD | 50–200 target | Below 50 wastes; above 200 strains MON |
| Replication size | 3 (CNP default) | `min_size = 2` |

## 6. High availability

- MON: 3 hosts (odd quorum), never co-located with OSDs.
- OSD: ≥ 3 hosts (for `size = 3`); spread across racks/AZs using CRUSH rules.
- Replication: `osd_pool_default_size = 3`, `osd_pool_default_min_size = 2` (CNP default).
- Writes acknowledged when `min_size` copies are durable; full redundancy at `size`.
