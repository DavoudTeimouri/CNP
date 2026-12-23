# Capacity Planning — High-Availability Node Counts

<!-- Section: HA node counts -->

How many physical/virtual nodes does each service need, and why. All counts assume the CNP design defaults: replication factor 3, quorum odd ≥ 3, and failure spread across ≥ 3 availability zones.

## 1. Node count summary

| Service | Min nodes | HA nodes | Nodes per AZ (≥3 AZs) | Reason |
|---------|-----------|----------|----------------------|--------|
| Operation Server | 1 | 2 (active/passive) | 1 + 1 | single control node; HA optional via VIP |
| Artifact Repository (Harbor/Nexus) | 1 | 2 | 1 + 1 | shared blob store, VIP failover |
| External LB (HAProxy+Keepalived) | 2 | 2 | 1 + 1 | VRRP requires ≥ 2 nodes |
| Ceph MON | 3 | 3 | 1 per AZ | etcd-like quorum |
| Ceph OSD | 3 | 6 | 2 per AZ | CRUSH size 3 / min_size 2 |
| Rook-Ceph MON | 3 | 3 | 1 per AZ | same as Ceph |
| Rook-Ceph OSD | 3 | 6 | 2 per AZ | 1 OSD pod per disk |
| K8s control plane | 3 | 3 | 1 per AZ | etcd quorum |
| K8s workers | 3 | 3+ | 1 per AZ | pod density + zone failure |
| K8s stateless replica | 2 | 3 | spread | survive node/zone loss |
| K8s stateful replica | 3 | 3 | spread | quorum + data safety |

## 2. Calculation logic

### 2.1 Quorum services (MON, etcd, control plane)

```
HA_nodes = smallest odd number ≥ 3
```

Why odd: split-brain avoidance. With 2 nodes and no witness, a network partition leaves neither side with majority. 3 nodes tolerate 1 failure.

### 2.2 Replicated storage (Ceph OSD, Rook OSD)

```
HA_nodes = R          (replication factor, minimum)
HA_nodes = 2 × R      (recommended, for rebalancing + drain headroom)
```

With `size = 3`, minimum 3 OSD hosts; 6 recommended so draining one node for maintenance still leaves 2 copies on remaining nodes without exceeding `min_size` constraints.

### 2.3 Stateless active/active (LB, frontend pods)

```
HA_nodes = V          (number of VIPs or active services)
HA_nodes ≥ 2          (no single point of failure)
```

CNP uses 2 VIPs → 2 LB nodes, each MASTER for one VIP, BACKUP for the other.

### 2.4 Kubernetes workers

```
Workers = max(ceil(pods / max_pods_per_node), ceil(cpu_pods / alloc_cpu), ceil(ram_pods / alloc_ram), Z)
```

`Z` (AZ count, typically 3) guarantees at least one node survives a zone failure without losing all replicas.

### 2.5 Failure tolerance table

| Configuration | Tolerates | Loses |
|---------------|-----------|-------|
| 3 MONs, size 3 | 1 MON down | cluster read-only until 1 recovers |
| 3 OSDs, size 3 | 1 OSD down | degraded (min_size 2) but available |
| 6 OSDs, size 3 | 1 OSD down + drain | fully redundant during maintenance |
| 2 LB nodes, 2 VIPs | 1 node down | both VIPs served by survivor |
| 3 K8s control plane | 1 down | control plane available |
| 3 K8s workers, 3 replicas | 1 node down | replicas reschedule |

## 3. Worked HA example

Reference cluster (from capacity-planning.md):

| Tier | Nodes | AZ spread | Survives |
|------|-------|-----------|----------|
| Operation Server | 1 | AZ-1 | no (single point; optional VIP HA) |
| Harbor/Nexus | 2 | AZ-1, AZ-2 | 1 node |
| LB | 2 | AZ-1, AZ-2 | 1 node (both VIPs) |
| Ceph MON | 3 | 1 per AZ | 1 MON |
| Ceph OSD | 6 | 2 per AZ | 1 node + drain |
| K8s control plane | 3 | 1 per AZ | 1 master |
| K8s workers | 20 | ~7 per AZ | multiple nodes |

Total compute nodes: ~34 physical/virtual machines.

## 4. Node count rules (cheat sheet)

```
MON / etcd / control plane        = 3 (odd, never 2)
OSD / stateful storage            = 3 minimum, 6 recommended, 1 per disk
LB / stateless active-active      = 2 minimum (1 per VIP)
K8s workers                       = max(pod-density calc, AZ count)
K8s stateless replicas            = 2 minimum, 3 for zone spread
K8s stateful replicas             = 3 minimum
```

## 5. What not to do

- **2 MONs / 2 etcd members**: no tie-breaker; partition = outage.
- **1 OSD with size 3**: writes fail (cannot reach min_size).
- **1 LB node**: VIP fails with the node; no VRRP failover.
- **1 K8s worker**: any node failure takes down all pods.
- **Co-locating MON and OSD**: CNP design forbids; MON I/O latency spikes under OSD load.
