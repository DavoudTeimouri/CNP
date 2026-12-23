# Capacity Planning — Cloud-Native Stack (CNP)

<!-- Section: Capacity Planning -->

This guide defines how to size every CNP component: Operation Server, artifact repository (Harbor/Nexus), external load balancer (HAProxy + Keepalived), Ceph (cephadm), Rook-Ceph, and Kubernetes. Every section gives the input variables, the calculation steps, the resource formulas, the maximums, and the high-availability node count.

## 1. Methodology (applies to every section)

### 1.1 Sizing order

1. **Workload** — requests/second, concurrent connections, images, objects, pods, disks.
2. **Base overhead** — OS + CNP services idle cost.
3. **Scale factor** — per-unit cost (per host, per image, per pod, per disk).
4. **Headroom** — run at ≤ 70 % CPU and ≤ 75 % RAM; leave room for bursts and upgrades.
5. **HA multiplier** — quorum (odd ≥ 3), replication (size 3 / min_size 2), replicas (≥ 2 per service).
6. **Maximum** — never exceed the component's hard ceiling (file descriptors, max-pods, OSD count, etcd quorum).

### 1.2 Formulas used throughout

| Symbol | Meaning |
|--------|---------|
| `N` | number of physical/virtual nodes |
| `H` | number of target hosts managed by the Operation Server |
| `F` | concurrent Ansible forks (default 100) |
| `I` | concurrent container image pulls/pushes |
| `B` | blob/object storage size (GiB) |
| `D` | number of OSD disks |
| `P` | number of Kubernetes pods |
| `R` | replication factor (Ceph `osd_pool_default_size`, K8s replicas) |
| `M` | headroom multiplier (1.43 = 70 % utilization target) |

```
RAM_node  = base_RAM + scale_RAM × unit_count    then × M
CPU_node  = base_CPU + scale_CPU × unit_count    then × M
Disk_node = base_disk + scale_disk × unit_count  then × M
Usable    = Raw_capacity / R × min_size          (Ceph/Rook)
Nodes_HA  = quorum_count (odd ≥ 3)  or  replica_count (stateless LB/K8s web)
```

### 1.3 Headroom rules

- **CPU**: sustain ≤ 70 % average, ≤ 85 % peak.
- **RAM**: sustain ≤ 75 % to avoid swap/OOM-kill; swap off on Ceph/K8s nodes.
- **Disk**: sustain ≤ 80 %; monitor inode usage on Ceph OSDs and container roots.
- **Network**: sustain ≤ 60 % of link capacity for burst headroom.

## 2. Component plans

- [Operation Server](./capacity-operation-server.md) — control node sizing by delegated task count.
- [Artifact Repository (Harbor/Nexus)](./capacity-artifact-repository.md) — image/object storage and container density.
- [External Load Balancer (HAProxy + Keepalived)](./capacity-external-load-balancer.md) — connection density and VRRP VIP count.
- [Ceph (cephadm, separated MON/OSD)](./capacity-ceph.md) — MON/OSD/PG math, replication, usable capacity.
- [Rook-Ceph (Kubernetes operator)](./capacity-rook-ceph.md) — Ceph on K8s with operator overhead.
- [Kubernetes](./capacity-kubernetes.md) — control plane, worker density, max-pods, HA replicas.
- [High-Availability Node Counts](./capacity-ha-nodes.md) — how many nodes per service and why.

## 3. Cluster-level maximums (hard ceilings)

| Component | Hard maximum | Notes |
|-----------|-------------|-------|
| Operation Server | 500 hosts per control node (Ansible forks ≤ 100) | Beyond this, split control nodes |
| Harbor | thousands of projects/repos; registry storage limited by Ceph/backend | Redis + jobservice concurrency bounded |
| HAProxy | ~50k–100k concurrent connections per GB RAM | File-descriptor limit (`ulimit -n`) |
| Keepalived | 255 VRIDs; 2 VIPs active/active in CNP design | VRRP unicast peer list |
| Ceph MON | 3–9 (odd); recommended 3 | etcd-like quorum |
| Ceph OSD | thousands per cluster; 1 OSD per disk | BlueStore, min 3 hosts for size 3 |
| Ceph PGs | ~50–200 PGs per OSD; total PGs power of 2 | `total_pgs = (num_osds × 100) / replica_size` |
| Rook-Ceph operator | 1 operator deployment; agent DaemonSet per node | Agent overhead per node |
| K8s control plane | 3 nodes (5 for very large clusters) | etcd quorum |
| K8s worker | 110 pods default (`--max-pods`); 5000 nodes cluster max | Reserve kube-system + eviction threshold |
| K8s replicas | stateless: ≥ 2 per deployment; stateful: ≥ 3 | Spread across zones |

## 4. Quick sizing example (reference cluster)

| Component | Nodes | vCPU/node | RAM/node | Disk | Role |
|-----------|-------|-----------|----------|------|------|
| Operation Server | 1 | 8 | 16 GB | 500 GB | control, mirror cache |
| Harbor/Nexus | 2 | 8 | 32 GB | 2 TB | artifact registry, active/passive |
| LB (HAProxy+Keepalived) | 2 | 4 | 8 GB | 100 GB | 2 VIPs active/active |
| Ceph MON | 3 | 2 | 8 GB | 200 GB | quorum |
| Ceph OSD | 6 | 16 | 64 GB | 4 × 3.84 TB NVMe | Bluestore, size 3 |
| K8s control plane | 3 | 4 | 16 GB | 200 GB NVMe | etcd + control plane |
| K8s workers | 6 | 16 | 64 GB | 500 GB | 600 pod capacity |

This reference assumes: 3 AZs, replication factor 3, 70 % CPU target, 75 % RAM target.
