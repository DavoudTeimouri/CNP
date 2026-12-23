# Capacity Planning — Operation Server (Step 0)

<!-- Section: Operation Server capacity -->

The Operation Server is the control node: it runs Ansible playbooks, holds the workspace (`/workspace`), mirrors/caches packages and container images, and orchestrates every other step. Size it for the **number of delegated tasks** (concurrent Ansible runs) and the **number of target hosts** it manages.

## 1. Inputs

| Variable | Meaning | Example |
|----------|---------|---------|
| `H` | Target hosts managed by this Operation Server | 50 |
| `F` | Concurrent Ansible forks (default 100) | 50 |
| `R` | Concurrent playbook runs (delegated tasks) | 5 |
| `C` | Container image / package cache size (GiB) | 500 |
| `L` | Log retention (GiB) | 50 |

## 2. Calculation steps

### Step 2.1 — Base (idle) cost

Ansible + Python + SSH agent + caching proxy + OS.

| Item | vCPU | RAM (GB) | Disk (GiB) |
|------|------|----------|------------|
| OS + base packages | 1 | 2 | 40 |
| Ansible + collections + Python | 1 | 2 | 20 |
| SSH + sudo + task orchestrator | 0.5 | 1 | 5 |
| **Base subtotal** | **2.5** | **5** | **65** |

### Step 2.2 — Per-concurrent-run cost

Each Ansible fork spawns SSH + Python + module execution on target(s).

| Item | vCPU per fork | RAM per fork (GB) |
|------|---------------|-------------------|
| Ansible fork (control side) | 0.25 | 0.25 |
| SSH multiplexing overhead | 0.1 | 0.1 |
| **Per fork subtotal** | **0.35** | **0.35** |

RAM for `F` concurrent forks: `F × 0.35 GB`.

### Step 2.3 — Artifact/package cache

Mirror cache and first-install tarballs (`/workspace/projects/*`).

- Disk: `C + 50 GiB` headroom.

### Step 2.4 — Logs

Ansible + bootstrap + play logs: `L` GiB with rotation.

## 3. Formulas

```
CPU_vCPU   = 2.5 + 0.35 × F           → round up, then × 1.43 (70 % headroom)
RAM_GB     = 5   + 0.35 × F + L/10    → round up, then × 1.33 (75 % headroom)
Disk_GiB   = 65 + C + 50
Network    = 1 Gbps minimum; 10 Gbps if H > 100 or C > 1 TiB
```

## 4. Worked example

Inputs: `H = 50`, `F = 50`, `R = 5`, `C = 500`, `L = 50`.

- CPU: `2.5 + 0.35 × 50 = 20 vCPU` → `20 × 1.43 ≈ 29 vCPU` → **32 vCPU**
- RAM: `5 + 0.35 × 50 + 50/10 = 27.5 GB` → `27.5 × 1.33 ≈ 36.6 GB` → **48 GB**
- Disk: `65 + 500 + 50 = 615 GiB` → **1 TiB** NVMe
- Network: **10 Gbps** (50 hosts, 500 GiB cache)

## 5. Maximums

| Parameter | Maximum | Reason |
|-----------|---------|--------|
| Concurrent Ansible forks | 100 | Ansible default hard ceiling |
| Target hosts per Operation Server | 500 | Beyond this, split control nodes |
| Concurrent delegated tasks | 20 | Control-node RAM/CPU saturation point |

## 6. High availability

- **Minimum**: 1 Operation Server (single control node by design).
- **HA option**: 2 Operation Servers (active/passive), shared `/workspace` via NFS/CephFS, floating VIP via the external load balancer. Only one runs playbooks at a time to avoid race conditions on inventory state.
