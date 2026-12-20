# Step 1: Internal Repository / Artifact Repository Manager

<!-- Step 1 guide. Description/usage live in README.md; this file is the full detail for this step. -->

Run from the Operation Server against the target server. You may skip this step entirely and use an existing artifact repository or the Internet for later steps.

## Choose a manager
<!-- Section: Choose a manager -->

Playbook asks (preset to skip asking with `-e artifact_manager=...`):

| Choice | Manager | Notes |
|--------|---------|-------|
| 1 (default) | **Harbor** | Recommended: OCI registry, proxy-cache replication, RBAC, vulnerability scanning |
| 2 | Nexus Repository | Multi-format (Docker, Maven, npm, PyPI, apt, Helm); heavier |
| 3 | Skip | Installs nothing; later steps use your existing artifact-repository/Internet |

> **Proxy-only need?** If all you need is an egress cache/proxy (not an artifact repository), install Squid yourself as a simple OS-package proxy (`apt/dnf install squid`, enable service, point clients' `http_proxy`/`https_proxy` at it). This repo does not deploy Squid — Harbor/Nexus above are the supported artifact managers.

Override with `-e` or the split files in `ops/ansible/vars/` (`artifact.yml` common, `harbor.yml`/`nexus.yml` per manager) — full candidate set (decision dumps are opt-in examples, see [Simplification guide](simplification-guide.md)):

- **Common:** `artifact_hostname`, `artifact_http_port`/`artifact_https_port`, `artifact_data_root` (`/workspace/projects`), `artifact_min_free_gb`, `artifact_config_overwrite`, `artifact_admin_password` (via `-e`/vault-if-enabled), `artifact_upstreams`, `artifact_image_source`, `artifact_offline_dir`/`artifact_offline_tar` (`artifact_admin_user` exists as informational only — Harbor always uses fixed `admin`)
- **Harbor:** `harbor_version`, `harbor_data_volume`, `harbor_db_password`/`harbor_redis_password` (vault), generated secrets (`harbor_core_secret`, `harbor_jobservice_secret`, `harbor_registry_password`, `harbor_csrf_key`, `harbor_robot_prefix`, `harbor_public_url` — empty = generated/derived), `harbor_auth_mode` + `harbor_ldap_*`, `harbor_smtp_*` (password via `-e`/vault-if-enabled), `harbor_token_expiration`, `harbor_log_max_size`/`harbor_log_max_file`, `harbor_redis_maxmemory`, `harbor_jobservice_workers`, `harbor_core_cpu_limit`/`harbor_core_mem_limit`, quotas/scan policy (UI/API, not vars)
- **Nexus:** `nexus_version`, `nexus_heap_min`/`nexus_heap_max`/`nexus_direct_memory` (Sonatype: `-Xms`=`-Xmx`, heap+direct ≤ ⅔ host RAM), `nexus_cpu_limit`/`nexus_mem_limit`/`nexus_nofile_limit`/`nexus_extra_ports`, docker ports (`nexus_anonymous_pull`/`nexus_blobstore_dir`/`nexus_allow_http` are Nexus UI/API settings, not vars)

## Prepare target OS
<!-- Section: Prepare target OS -->

```bash
# (add --vault-password-file /workspace/.vault_pass only if vault enabled)
ansible-playbook -i inventory.yml -l <artifact-host> ops/ansible/os-prep-artifact-repository.yml
```

Role wrapper imports `os-prep-common.yml` first, then container-runtime infrastructure (`os-prep-container-runtime.yml` — Docker|Podman, not a role), then artifact-repository-role extras (packages/services from `vars/common.yml`; sysctl from `ops/ansible/sysctl/artifact-repository.yml` — `artifact_repository_sysctl`). Each future role gets its own `os-prep-<role>.yml` wrapper + `sysctl/<role>.yml`; common logic stays shared and applies **no** sysctl.

`br_netfilter` is loaded and persisted before bridge sysctls. Artifact-repository sysctl (trimmed to non-default values only): bridge/ip forwarding (`net.ipv4.ip_forward`, `bridge-nf-call-*`, default OFF) for container networking; ingress backlog/port-range for push/pull bursts; `vm.overcommit_memory=1`, `vm.swappiness=10` for DB/cache stability. `vm.max_map_count` applied only-if-low (floor 262144, never lowers higher defaults). Keys matching modern distro defaults (`somaxconn=4096`, `tcp_tw_reuse=2`, `fs.file-max`/`nr_open`, RAM-scaled `tcp_max_syn_backlog`) are intentionally omitted.

Deploy playbook checks disk (`artifact_min_free_gb`, default 100 GB — informational only, never blocks), artifact ports free, and container runtime presence (does not install it ad hoc — the prep wrapper above already installed it via `os-prep-container-runtime.yml`; standalone prep: [Container Runtime Preparation](container-runtime.md)).

## Resource recommendations
<!-- Section: Resource recommendations -->

Informational only — printed at deploy start, never enforced (same model as disk). Enforce with Compose caps below only on small/shared hosts.

| Manager | Minimum (vendor) | Recommended | Notes |
|---------|------------------|-------------|-------|
| Harbor | 2 CPU / 4 GB RAM / 40 GB disk | **4 CPU / 8 GB RAM / 160 GB disk** | Official Harbor prerequisites. Disk grows with images; `artifact_min_free_gb` (default 100 GB) is our printed recommendation. |
| Nexus | 8 GB RAM host (4 GB heap + 2 GB direct) | **XS profile: 4 vCPU / 16 GB RAM per node** | Sonatype: allocate ≤ ⅔ host RAM to Nexus (heap + direct ≤ ⅔); `-Xms` must equal `-Xmx`. Our defaults (`4g`/`4g`/`2g`) fit the 8 GB profile — scale all three together for 16 GB+ hosts (e.g. `8g`/`8g`/`4g`). |
| (proxy only) | — | — | Squid is not deployed by this repo; see Choose a manager note. |

**Compose caps (opt-in, empty = unlimited):** `harbor_core_cpu_limit`/`harbor_core_mem_limit` render `deploy.resources.limits` (+ 512M reservation) on Harbor `core` only — other Harbor services stay uncapped by default. `nexus_cpu_limit`/`nexus_mem_limit` render limits (+ 4G reservation) on the Nexus service; container memory limit must exceed heap+direct or the JVM is OOM-killed. `harbor_jobservice_workers` (default `10`, valid 1–100) sets Harbor's jobservice worker pool via `WORKER_POOL_SIZE`.

## Host layout and volumes
<!-- Section: Host layout and volumes -->

On the **artifact-repository target host** (not the Operation Server), everything for this step lives under `/workspace/projects/<manager>/`. Data, configs, logs, and bind mounts stay host-visible folders — backup = copy the folder.

```text
/workspace/projects/harbor/
├── docker-compose.yml      # rendered by playbook (overwrite-prompted)
├── config/                 # rendered per-service config (0600); mounted ro file-by-file
│   ├── registry/  core/  db/  jobservice/  registryctl/  portal/  log/  proxy/  shared/
├── data/                   # Harbor data volume (registry/database/redis/secret/jobservice/logs)
│   └── secret/{core,registry,keys}/  # CA pair, htpasswd, generated secrets (0600)
├── logs/                   # container logs (bind-mounted)
└── images/                 # offline tarballs (optional)

# Nexus: /workspace/projects/nexus/{docker-compose.yml,data/,logs/,images/}
```

Container mounts (Harbor example — Nexus follows the same pattern):

| Host path (`/workspace/projects/<manager>/…`) | Container path | Mode |
|---|---|---|
| `data/registry` | `/storage` (registry, registryctl) | **rw** |
| `data/database` | `/var/lib/postgresql/data` | **rw**, `:z` |
| `data/redis` | `/data` | **rw**, `:z` |
| `data/jobservice` | `/var/log/jobs/` | **rw** |
| `data/logs` (via `logs/`) | `/var/log/` | **rw** |
| `config/registry/config.yml`, `data/secret/registry/passwd`, `data/secret/registry/root.crt` | `/etc/registry/{config.yml,passwd,root.crt}` | ro |
| `config/{core,db,jobservice,registryctl,portal,log}/*`, `config/proxy/nginx.conf`, `config/shared/trust-certificates` | per-service `/etc/...` config | ro (`0600` host files) |
| Nexus `data/` | `/nexus-data` | **rw** |
| Nexus `logs/` | `/nexus-data/log` | **rw** |

Rule: mounts containers must **write** to (data, job logs, container logs, caches) are `rw`; all rendered config/env/secret files stay `ro` single-file mounts. Harbor ownership follows upstream image UIDs (`10000` app, `999` Postgres/Redis, `200` Nexus) — set by the playbook, not root.

**Harbor secrets:** admin/DB/Redis passwords come via `-e`/vault-if-enabled (empty admin/DB refuses deploy). Internal secrets (`harbor_core_secret` 16, `harbor_jobservice_secret` 16, `harbor_registry_password` 32, `harbor_csrf_key` 32, `harbor_robot_prefix` 8) are generated once on the target, persisted `0600` under `data/secret/keys/`, reused on re-runs; set via `-e` to pin. Registry CA pair (`secret/core/private_key.pem` + `secret/registry/root.crt`, `openssl` 3650d) and htpasswd (`secret/registry/passwd`, bcrypt) are generated once and stable. `harbor_public_url` empty = derived from `artifact_hostname` + TLS/ports. Secrets never render into `docker-compose.yml` (env files `0600`).

## Deploy
<!-- Section: Deploy -->

```bash
# Interactive choice (+ manager/version prompts):
ansible-playbook -i inventory.yml -l <artifact-host> ops/ansible/deploy-artifact-repository.yml

# Preset (no prompts; versions user-chosen, supported list below):
ansible-playbook -i inventory.yml -l <artifact-host> ops/ansible/deploy-artifact-repository.yml \
  -e artifact_manager=harbor -e harbor_version=latest

# Add --vault-password-file /workspace/.vault_pass to any command ONLY if vault enabled.
```

Images are **user-chosen versions — default `latest`, never forced**. Playbook prompts for the version (press Enter for `latest`, or type a supported version like `2.13.2`); preset with `-e harbor_version=latest|2.13.2` / `-e nexus_version=latest|3.70.1` to skip asking. Harbor tags render as `latest` or `v<x.y.z>` automatically. Compose files are templated to `{{ artifact_data_root }}/<manager>/`, existing files prompt before overwrite (same framework as `os-prep-common.yml`).

### Supported versions (kept updated here)

| Manager | Variable | Default | Supported (tested/known) |
|---------|----------|---------|--------------------------|
| Harbor | `harbor_version` | `latest` | `latest`, `2.13.2`, `2.13.1`, `2.12.x`, `2.11.x` |
| Nexus | `nexus_version` | `latest` | `latest`, `3.70.1`, `3.69.x`, `3.68.x` |

Update this table whenever defaults or tested pins change. `latest` floats — pin explicitly for reproducible deploys.

**First install without an artifact repository (chicken-and-egg):** the manager's own images must come from somewhere before any registry exists. Two supported ways:

- **Online (default `artifact_image_source=auto`):** target pulls user-chosen-version images (`latest` by default) from Docker Hub directly. Works when the target has Internet (or an apt/proxy path) — no registry needed yet.
- **Offline tarball:** on any connected machine, export once: `docker save $(docker images --format '{{.Repository}}:{{.Tag}}' | grep -E 'goharbor|sonatype') -o harbor-2.13.2.tar` (adjust name/version), copy the tar to the controller, then replay with `-e artifact_image_source=offline` (tar under `{{ artifact_data_root }}/<manager>/images/` or set `artifact_offline_dir`/`artifact_offline_tar`). Playbook `docker load`s it and renders `pull_policy: never`, so Compose never touches the network.

If neither path works (no Internet, no tarball), compose fails on pull — fix connectivity or supply the tar, then re-run.

## Use it
<!-- Section: Use it -->

- **Harbor:** login at `https://{{ artifact_hostname }}`, create a project, add proxy-cache replication rules for upstreams in `artifact_upstreams` (Docker Hub, Quay by default; list grows during the project), then `docker login`, tag, and push images.
- **Nexus:** initial admin password in `{{ artifact_data_root }}/nexus/data/admin.password`; create docker hosted/proxy repositories for each upstream, then push/pull via the configured ports.

Skip mode reports the `artifact_url` / insecure / credential conventions later steps will consume (in play output).
