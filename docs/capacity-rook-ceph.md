# Capacity Planning — Rook-Ceph (Kubernetes Operator)

<!-- Section: Rook-Ceph capacity -->

Rook-Ceph runs the same Ceph daemons (MON, MGR, OSD) inside Kubernetes containers. Capacity = Ceph capacity + Kubernetes operator overhead + K8s node reservation.

## 1. Inputs

| Variable | Meaning | Example |
|----------|---------|---------|
| `D` | OSD disks (one per disk, via PVC) | 12 |
| `R` | CRUSH replicated size | 3 |
| `H_k8s` | K8s worker nodes | 6 |
| `disks_per_node` | Disks available per K8s node | 2 |
| `raw_per_disk` | GiB per disk | 3,840 |

## 2. Calculation steps

### Step 2.1 — Ceph capacity (same as bare-metal Ceph)

Use the Ceph section formulas for MON, OSD, PG, raw/usable capacity. Rook creates one `Volume` per OSD disk via PVC; each OSD pod consumes one disk.

```
Raw_GiB   = D × raw_per_disk
Usable_GiB = Raw_GiB / R
PG_total   = same as Ceph (power of 2, 50–200 per OSD)
```

## 3. Operator overhead (add on top of K8s worker capacity)

| Component | vCPU | RAM (GB) | Runs on |
|-----------|------|----------|---------|
| Rook operator | 1 | 1 | 1 deployment (leader elected) |
| Rook agent (DaemonSet) | 0.25 | 0.25 | every K8s worker node |
| MON pod | 2 | 8 | 3 pods |
| MGR pod | 1 | 4 | 1–2 pods |
| OSD pod | 1 + 1/disk | 4 + 4/disk | 1 per disk |

### Step 3.1 — K8s worker reservation

Each worker node running OSD pods must reserve:

```
Reserve_CPU_per_node  = 0.25 (agent) + 1 × osd_pods_on_node
Reserve_RAM_per_node  = 0.25 (agent) + 4 + 4 × osd_pods_on_node   (GB)
Reserve_Disk_per_node = 100 (OS) + raw_per_disk × osd_pods_on_node (GiB)
```

With 2 disks per node: `Reserve_CPU = 0.25 + 2 = 2.25 vCPU`; `Reserve_RAM = 0.25 + 4 + 8 = 12.25 GB`.

## 4. Formulas

```
Raw_GiB      = D × raw_per_disk
Usable_GiB   = Raw_GiB / R
OSD_pods     = D
OSD_nodes    = ceil(D / disks_per_node)   (≥ 3, disjoint from MON)
MON_pods     = 3
MGR_pods     = 1–2
K8s_nodes    = OSD_nodes + worker_nodes_for_apps   (MON/MGR can share worker nodes if resources allow)
CPU_k8s_node = 2 + 1 × disks_per_node + agent_overhead
RAM_k8s_node = 4 + 4 × disks_per_node + agent_overhead
Disk_k8s_node = 100 + raw_per_disk × disks_per_node
Network      = 10 Gbps (OSD replication over pod network)
```

## 5. Worked example

Inputs: `D = 12`, `raw_per_disk = 3,840 GiB`, `R = 3`, `H_k8s = 6`, `disks_per_node = 2`.

- Raw: `46,080 GiB` → **45 TiB raw**
- Usable: `15,360 GiB` → **15 TiB usable**
- PGs: `512` (43 PGs/OSD; consider 1024 → 85 PGs/OSD)
- OSD nodes: `ceil(12 / 2) = 6` hosts
- Per OSD node: `2 + 2 = 4 vCPU`; `4 + 8 = 12 GB` RAM; `100 + 7,680 = 7,780 GiB` disk
- Operator: 1 vCPU, 1 GB (cluster-wide)
- Agents: 0.25 vCPU, 0.25 GB per node × 6 = 1.5 vCPU, 1.5 GB
- MON: 3 pods (can share worker nodes if capacity allows)

Total K8s worker nodes needed: 6 OSD nodes + app worker nodes (see Kubernetes capacity section).

## 6. Maximums

| Parameter | Maximum | Notes |
|-----------|---------|-------|
| OSD pods | thousands | 1 OSD per PVC/disk |
| Operator replicas | 1 (leader election) | Do not scale operator |
| Agent DaemonSet | 1 per node | Required on every node with OSD/MON |
| Rook version | match Ceph version (Squid v19) | Check Rook-Ceph compatibility matrix |

## 7. High availability

- MON: 3 pods on 3 different nodes.
- OSD: ≥ 3 nodes with disks; CRUSH rules spread across failure domains.
- MGR: 1 active + standby; failover automatic.
- Rook operator: leader election; if leader pod dies, another takes over (no data-plane impact).

## 8. Differences from bare-metal Ceph

| Item | Bare-metal Ceph | Rook-Ceph |
|------|-----------------|-----------|
| OSD deployment | `ceph orch daemon add osd` | Rook creates `StorageClass` + PVC + OSD pod |
| Disk management | `ceph orch device zap` + manual | Rook manages PVC lifecycle |
| MON placement | `ceph orch apply mon --placement` | Rook places MONs across nodes |
| Upgrades | `cephadm upgrade` | Rook operator image upgrade |
