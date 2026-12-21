# Container Runtime Preparation (infrastructure, not a role)

<!-- Container runtime guide. Description/usage live in README.md; this file is the full detail for this step. -->

Any host that runs containers gets its runtime prepared **before** deploying workloads — Docker or Podman, chosen by you, customized by vars. This is **infrastructure every container host needs**, not a host role: an artifact-repository host's *role* is artifact-repository, it merely *needs* a runtime (wrappers import this playbook). Runs from the Operation Server; role wrappers import common prep first, then this file (`os-prep-artifact-repository.yml` already does common → runtime → role extras).

## Choose a runtime
<!-- Section: Choose a runtime -->

Playbook asks (preset to skip asking with `-e container_runtime=...`):

| Choice | Runtime | Config file rendered |
|--------|---------|----------------------|
| 1 (default) | **Docker** | `/etc/docker/daemon.json` (+ optional systemd proxy drop-in) |
| 2 | **Podman** | `/etc/containers/registries.conf` + `containers.conf` |

Decision dumps are opt-in (`ops/ansible/examples/decision-logs.yml`); playbooks do not print customization vars at start. Override with `-e` or `ops/ansible/vars/common.yml` + `ops/ansible/vars/runtime.yml`:

- **Network:** `container_bridge_network` (Docker `bip`, default `172.31.0.1/24`), `container_bridge_subnet` (`fixed-cidr`, empty = derive), `container_default_pool`/`container_default_pool_size` (`172.30.0.0/16`/24), `container_mtu`, Podman `container_network_backend` (`netavark`|`cni`), `container_dns_bind_port`
- **Registries:** `container_registry_mirrors` (pull-through mirrors, first wins), `container_insecure_registries` (HTTP/self-signed hosts, e.g. your artifact repository)
- **Storage/logs:** `container_data_root` (empty = distro default), `container_storage_driver` (`overlay2`/`overlay`|`vfs`), `container_log_driver` + `container_log_max_size`/`container_log_max_file`, Docker `container_live_restore`, `container_max_concurrent_downloads`/`uploads`
- **Egress proxy (pulls):** `container_http_proxy`/`container_https_proxy`/`container_no_proxy` → Docker systemd drop-in

## Prepare
<!-- Section: Prepare -->

```bash
# Standalone run is RUNTIME-ONLY (installs Docker/Podman + Compose, renders config).
# Run common prep for this host first (see Host preparation order in README.md):
ansible-playbook -i inventory.yml -l <host> ops/ansible/os-prep-common.yml
ansible-playbook -i inventory.yml -l <host> ops/ansible/os-prep-container-runtime.yml

# Preset (no prompt), e.g. Docker + internal artifact repo as mirror/insecure:
ansible-playbook -i inventory.yml -l <host> ops/ansible/os-prep-container-runtime.yml \
  -e container_runtime=docker \
  -e 'container_insecure_registries=["artifacts.example.com:5000"]' \
  -e 'container_registry_mirrors=["https://artifacts.example.com"]'

# Podman example:
ansible-playbook -i inventory.yml -l <host> ops/ansible/os-prep-container-runtime.yml \
  -e container_runtime=podman

# Add --vault-password-file /workspace/.vault_pass to any command ONLY if vault enabled.
```

What it does:

1. (Standalone only) run common prep for this host first — this playbook does **not** import it. Role wrappers (e.g. artifact-repository) import common → runtime → role automatically.
2. Prompts/preset runtime (decision dumps are opt-in examples; playbooks print no config dump).
3. Loads and persists `br_netfilter` (`/etc/modules-load.d/br_netfilter.conf`) before applying runtime sysctl from `ops/ansible/sysctl/container-runtime.yml`. The `vm.max_map_count` floor 262144 is applied only when the `sysctl -n`-probed current value is lower.
4. Installs runtime packages (`container_runtime_packages[docker|podman][Debian|RedHat]`).
5. **Docker:** renders `/etc/docker/daemon.json` (backup + prompt before overwrite), optional proxy drop-in, enables/starts service. Verify with `docker info`.
6. **Podman:** renders `/etc/containers/registries.conf` (mirrors + insecure) and `containers.conf` (runtime/network/log). Verify with `podman info`.

Existing `daemon.json` / `registries.conf` prompt before overwrite; backups kept.

## Relation to other steps
<!-- Section: Relation to other steps -->

- **Bootstrap (Step 0)** installs **no** runtime — by design. Runtime installation lives **only** in this playbook (packages via `container_runtime_packages`, Compose verified, service enabled).
- **Step 1 deploy** assumes a prepared runtime: it checks `docker/podman --version` (probe result in recap; prep command is in this guide / examples). It no longer installs Docker ad hoc.
- **Compose note (Podman):** templates use `pull_policy` + bind mounts compatible with `podman-compose`; Docker-specific `depends_on`/`networks` behave the same. Pick runtime per host, deploy unchanged.

## Sysctl ownership
<!-- Section: Sysctl ownership -->

Runtime sysctl lives in `ops/ansible/sysctl/container-runtime.yml`, applied only after `br_netfilter` is loaded and persisted. Artifact-repository sysctl (`sysctl/artifact-repository.yml`) still applies on artifact hosts via its wrapper — overlapping bridge keys are identical by design, DB/JVM extras stay role-owned. `vm.max_map_count` is probed via `sysctl -n vm.max_map_count` and applied as a floor (262144), never lowering higher values. The Docker proxy drop-in (`http-proxy.conf`) is rendered as a valid systemd drop-in with a `[Service]` header.
