# Capacity Planning — Artifact Repository (Harbor / Nexus)

<!-- Section: Artifact Repository capacity -->

Step 1 deploys Harbor (recommended) or Nexus as the artifact repository. Size for concurrent image pulls/pushes, blob storage, and chart/Helm storage.

## 1. Harbor vs Nexus sizing profile

| Item | Harbor | Nexus |
|------|--------|-------|
| Architecture | Multi-container (core, registry, portal, jobservice, database, redis, trivy optional, chartmuseum optional) | Single Java process (+ optional blob store) |
| Minimum vCPU | 8 (4 core + 2 db + 1 redis + 1 portal) | 4 |
| Minimum RAM (GB) | 16 (core 4 + db 4 + redis 2 + jobservice 2 + portal 2 + overhead) | 8 (Java heap 4 + OS + overhead) |
| Base disk (GiB) | 100 (config + indexes) | 50 |
| Blob storage | Ceph/S3/external object store | Ceph/S3/external or local disk |

## 2. Calculation steps

### Step 2.1 — Base cost

Harbor runs on Docker Compose with `pull_policy: never` for offline first-install.

| Component | vCPU | RAM (GB) | Disk (GiB) |
|-----------|--------|----------|------------|
| Harbor core | 2 | 4 | 20 |
| Registry (blobs served locally) | 2 | 2 | 20 |
| Portal | 1 | 2 | 10 |
| Jobs service | 1 | 2 | 10 |
| PostgreSQL | 2 | 4 | 40 |
| Redis | 1 | 2 | 10 |
| Trivy (optional scanner) | 2 | 4 | 20 |
| **Harbor base subtotal** | **11** | **18** | **130** |

Nexus (single Java process): 4 vCPU, 8 GB RAM, 50 GiB base disk + blob store.

### Step 2.2 — Blob storage (the dominant cost)

Formula per image:

```
layers_per_image   = average layers pushed
layer_size_GiB     = average uncompressed layer size (GiB)
images             = number of distinct images
versions           = average tags per image
blob_GiB           = images × versions × layers_per_image × layer_size_GiB
```

Blob store is replicated (Ceph size 3) if backed by Ceph; multiply blob_GiB by 3 for raw Ceph consumption.

### Step 2.3 — Concurrency (pulls/pushes)

Registry connection density:
- `I` concurrent pulls/pushes.
- Each active pull holds 1–3 registry connections.
- Harbor registry container: tune `REGISTRY_HTTP_MAX_CONNS` (default 100). Set `≥ I × 3`.
- Redis pub/sub for jobservice notifications: `I × 0.1` connections.

### Step 2.4 — Formulas

```
CPU_vCPU   = base_CPU + 0.5 × I             → × 1.43 (70 % headroom)
RAM_GB     = base_RAM + 0.5 × I             → × 1.33 (75 % headroom)
Blob_GiB   = images × versions × layers × layer_size
Raw_Ceph   = Blob_GiB × 3                   (replication size 3)
Disk_GiB   = base_disk + blob_local_cache   (if not using external object store)
Network    = 10 Gbps if I > 50 or Blob_GiB > 1 TiB
```

## 3. Worked example — Harbor

Inputs: `images = 200`, `versions = 5`, `layers = 8`, `layer_size = 0.5 GiB`, `I = 100`, Trivy enabled.

- Blob: `200 × 5 × 8 × 0.5 = 4,000 GiB` → **4 TiB blobs**
- Raw Ceph (size 3): `4,000 × 3 = 12,000 GiB` → **12 TiB raw**
- CPU: `11 + 0.5 × 100 = 61 vCPU` → `61 × 1.43 ≈ 87 vCPU` → **96 vCPU** (2 nodes × 48)
- RAM: `18 + 0.5 × 100 = 68 GB` → `68 × 1.33 ≈ 90 GB` → **96 GB** (2 nodes × 48)
- Disk: 130 GiB base + local cache → **500 GiB per node** NVMe
- Network: **10 Gbps** (100 concurrent I/O)

## 4. Worked example — Nexus

Inputs: `images = 200`, `versions = 5`, `layers = 8`, `layer_size = 0.5 GiB`, `I = 50`.

- Blob: **4 TiB** (same as Harbor)
- Raw Ceph: **12 TiB**
- CPU: `4 + 0.5 × 50 = 29 vCPU` → `29 × 1.43 ≈ 41 vCPU` → **48 vCPU**
- RAM: `8 + 0.5 × 50 = 33 GB` → `33 × 1.33 ≈ 44 GB` → **48 GB**
- Disk: 50 GiB base → **500 GiB per node** NVMe

## 5. Maximums

| Parameter | Harbor | Nexus |
|-----------|--------|-------|
| Concurrent pulls/pushes | 200 (registry MAX_CONNS) | 100 (thread pool) |
| Projects/repos | thousands | hundreds |
| Blob store | Ceph/S3 external (unbounded) | Ceph/S3/local disk |
| Nodes | 2+ active/passive | 2+ active/passive |

## 6. High availability

- **Minimum**: 1 node.
- **HA**: 2 nodes (active/passive), shared Ceph/S3 blob store, floating VIP via external load balancer. Harbor database (PostgreSQL) must be HA or Ceph-backed; use `external_database` if > 1 node.
- **Do not run Harbor and Nexus on the same node** — port collisions (registry 5000 vs Nexus 8081/5000/5001) and memory contention.
