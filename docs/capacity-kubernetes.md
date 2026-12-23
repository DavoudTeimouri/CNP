# Capacity Planning — Kubernetes

<!-- Section: Kubernetes capacity -->

Kubernetes capacity = control plane + worker nodes. Size control plane for etcd quorum and API server load; size workers for pod density and resource requests.

## 1. Inputs

| Variable | Meaning | Example |
|----------|---------|---------|
| `P` | Total pods (all namespaces) | 600 |
| `p_cpu` | Average CPU request per pod (vCPU) | 0.5 |
| `p_ram` | Average RAM request per pod (GB) | 0.5 |
| `N_max` | Max pods per node (kubelet `--max-pods`) | 110 |
| `Z` | Availability zones | 3 |
| `R` | Control plane replicas | 3 |

## 2. Calculation steps

### Step 2.1 — Control plane (HA)

Control plane nodes run etcd, kube-apiserver, kube-controller-manager, kube-scheduler.

| Item | vCPU | RAM (GB) | Disk |
|------|------|----------|------|
| etcd (per member) | 2 | 8 | 200 (NVMe, < 10 ms p99 latency) |
| kube-apiserver | 2 | 4 | 50 |
| kube-controller-manager + scheduler | 1 | 2 | 20 |
| OS + kubelet | 1 | 2 | 50 |
| **Per control plane node** | **6** | **16** | **320** |

- Count: **3 nodes minimum** (odd quorum). 5 nodes for very large clusters (> 5,000 nodes).
- etcd members must be on separate nodes/hosts.

### Step 2.2 — Worker node allocatable capacity

Kubelet reserves resources for system components:

```
Allocatable_CPU  = Node_CPU − kube_reserved − system_reserved
Allocatable_RAM  = Node_RAM − kube_reserved − system_reserved − eviction_threshold
Allocatable_pods = min(N_max, Allocatable-based pod limit)
```

Typical reservations:
- `kube_reserved`: CPU 100m–500m, RAM 256 MiB–1 GiB
- `system_reserved`: CPU 200m–1 GiB, RAM 256 MiB–2 GiB
- `eviction-threshold`: `memory.available < 10%` or `1 GiB`

Example worker node (16 vCPU, 64 GB RAM, `--max-pods=110`):
- Reserve: 1 vCPU, 4 GiB RAM
- Allocatable: 15 vCPU, 60 GB RAM
- Max pods: min(110, floor(60 / 0.5) = 120, floor(15 / 0.5) = 30) → **30 pods** (CPU-bound in this example)

### Step 2.3 — Worker node count

```
Total_pod_cpu   = P × p_cpu
Total_pod_ram   = P × p_ram
Alloc_cpu_node  = Node_CPU − reserve_cpu
Alloc_ram_node  = Node_RAM − reserve_ram − eviction
Nodes_cpu       = ceil(Total_pod_cpu / Alloc_cpu_node)
Nodes_ram       = ceil(Total_pod_ram / Alloc_ram_node)
Nodes_pods      = ceil(P / max_pods_per_node)
Worker_nodes    = max(Nodes_cpu, Nodes_ram, Nodes_pods, Z)
```

`Z` ensures at least one node per zone for zone failure survival.

### Step 2.4 — Replicas per workload

| Workload type | Minimum replicas | Reason |
|---------------|-----------------|--------|
| Stateless frontend | 2 | one node failure |
| Stateful (DB, message queue) | 3 | quorum + data redundancy |
| Critical infra (ingress, monitoring) | 3 | survive zone loss |
| Ceph/Rook OSD (K8s pod) | 1 per disk | spread across nodes |

Spread constraint: use `topologySpreadConstraints` or `podAntiAffinity` so replicas land on different nodes/zones.

## 3. Formulas

```
CPU_workers   = ceil((P × p_cpu) / (Node_CPU − reserve_cpu)) × M
RAM_workers   = ceil((P × p_ram) / (Node_RAM − reserve_ram)) × M
Nodes_total   = max(Nodes_cpu, Nodes_ram, ceil(P / N_max), Z)
Control_plane = 3 (5 for > 5,000 nodes)
```

Where `M = 1.43` (70 % headroom).

## 4. Worked example

Inputs: `P = 600`, `p_cpu = 0.5`, `p_ram = 0.5`, `N_max = 110`, `Z = 3`, worker node = 16 vCPU / 64 GB.

- Total pod CPU: `600 × 0.5 = 300 vCPU`
- Total pod RAM: `600 × 0.5 = 300 GB`
- Per-node allocatable: 15 vCPU, 60 GB RAM, 110 pods
- `Nodes_cpu = ceil(300 / 15) = 20`
- `Nodes_ram = ceil(300 / 60) = 5`
- `Nodes_pods = ceil(600 / 110) = 6`
- `Z = 3`
- `Worker_nodes = max(20, 5, 6, 3) = 20`

Result: **3 control plane + 20 workers** = 23 nodes.

- Per-zone: ceil(20 / 3) = 7 nodes per zone (uneven spread acceptable).
- Deployments: stateless ≥ 2 replicas; stateful ≥ 3 replicas; spread via `topology.kubernetes.io/zone`.

## 5. Maximums

| Parameter | Maximum | Notes |
|-----------|---------|-------|
| Cluster size | 5,000 nodes | Kubernetes official |
| Pods per node | 110 (default `--max-pods`) | Increase with caution; CNI/IP limits |
| Pods per cluster | 150,000 (5,000 × 110) | Theoretical |
| Control plane nodes | 3 (9 for extreme) | etcd quorum overhead |
| etcd members | 3 (5) | Odd quorum |
| Replicas per stateless deployment | 2+ | One per zone ideally |

## 6. High availability

- **Control plane**: 3 nodes, etcd quorum, separate etcd members on separate nodes.
- **Workers**: ≥ 3 nodes (one per AZ minimum). More nodes = smaller blast radius per node failure.
- **Pods**: stateless ≥ 2 replicas with `topologySpreadConstraints` across zones; stateful ≥ 3 replicas (e.g., Rook OSD, Prometheus, database).
- **Ingress**: ≥ 2 replicas behind the external load balancer VIPs.
- **Eviction**: `eviction-threshold` prevents node pressure from cascading; set `hard-eviction-threshold` on kubelet.
