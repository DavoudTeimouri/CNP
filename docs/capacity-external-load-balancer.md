# Capacity Planning — External Load Balancer (HAProxy + Keepalived)

<!-- Section: External Load Balancer capacity -->

Step 2 deploys HAProxy + Keepalived with two VIPs in active/active mode. Size for connection density, request rate, and VRRP peer count — not for storage.

## 1. Inputs

| Variable | Meaning | Example |
|----------|---------|---------|
| `C` | Concurrent client connections (TCP) | 50,000 |
| `R` | Requests/second (HTTP small objects) | 50,000 |
| `B` | Average response body size (KB) | 50 |
| `V` | Number of VIPs (active/active) | 2 |
| `N` | Number of LB nodes | 2 |
| `B` | Backend servers per VIP | 10 |

## 2. Calculation steps

### Step 2.1 — Connection density (HAProxy)

HAProxy is single-process, event-driven. The binding limit is file descriptors:

```
max_conns  = ulimit -n / 2      (each TCP connection uses 2 fds)
fd_ulimit  = 65535 (recommended) → max_conns ≈ 32,000
```

Per node with `ulimit -n 100000`: `max_conns ≈ 50,000`.

Per-VIP split in active/active: `C / V` per VIP.

### Step 2.2 — Request rate / throughput

Small-object HTTP at 1 Gbps:

```
rps_1Gbps ≈ 80,000–100,000   (small responses)
rps_10Gbps ≈ line rate        (limited by CPU, not link)
```

CPU estimate:
```
CPU_vCPU = R / 25,000   (small object, keep-alive)
         = R × B_KB / 1,000,000   (throughput-bound, rough)
```

### Step 2.3 — RAM

HAProxy RAM is mostly connection tables:
```
RAM_GB = 2 (base) + C × 0.00005   (50 KB per conn table entry)
```

Keepalived: negligible (1 vCPU, 1 GB RAM).

### Step 2.4 — Formulas

```
CPU_vCPU   = max(2, R / 25,000)        → × 1.43
RAM_GB     = 2 + C × 0.00005 + 1 (keepalived) → × 1.33
Disk_GiB   = 100 (OS + logs + configs)
ulimit     = C × 2 + 10,000
Network    = 1 Gbps if R < 50,000; 10 Gbps if R ≥ 50,000
```

## 3. Worked example

Inputs: `C = 50,000`, `R = 50,000`, `V = 2`, `N = 2`.

- Per-VIP connections: `50,000 / 2 = 25,000`
- CPU: `max(2, 50,000 / 25,000) = 2 vCPU` → `2 × 1.43 ≈ 3 vCPU` → **4 vCPU per node**
- RAM: `2 + 50,000 × 0.00005 + 1 = 5.5 GB` → `5.5 × 1.33 ≈ 7.3 GB` → **8 GB per node**
- ulimit: `50,000 × 2 + 10,000 = 110,000` → set `ulimit -n 131072`
- Disk: **100 GiB**
- Network: **10 Gbps** (50k rps at edge)

## 4. Maximums

| Parameter | Maximum | Notes |
|-----------|---------|-------|
| Concurrent TCP connections | ~50,000 per node (ulimit 131072) | File-descriptor bound |
| Requests/second | ~100,000 per node at 10 Gbps | CPU-bound at small object size |
| VRIDs | 255 | Keepalived limit |
| VIPs | 2 (CNP design active/active) | Unlimited in theory, CNP uses 2 |
| Keepalived peers | Unlimited (unicast list) | CNP uses peer list of all LB nodes |
| Backend servers per VIP | Hundreds | Health-check CPU scales with count |

## 5. High availability

- **Minimum**: 2 LB nodes (required for VRRP failover).
- **VIP assignment**: VIP 1 → node 1 (MASTER, priority 150), VIP 2 → node 2 (MASTER, priority 150); each node BACKUP (priority 100) for the other VIP → active/active.
- **Failure detection**: `vrrp_script chk_haproxy` with `weight 75`, `fall 2 rise 2`; if HAProxy dies on MASTER, VIP shifts to BACKUP node which then becomes MASTER for both VIPs.
- **Network requirement**: VRRP protocol 112 (unicast) between LB nodes on the same L2 segment; firewall must allow protocol 112.
