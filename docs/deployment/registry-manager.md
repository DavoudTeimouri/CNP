# Registry Manager: Nexus + Harbor

Separated server hosting repository/registry managers for the Cloud-Native Stack. Deployed via Docker Compose on a dedicated VM.

## Overview

| Component | Purpose | Type |
|---|---|---|
| **Sonatype Nexus** | Artifact repository (Maven, npm, Helm, raw, Docker) | Repository Manager |
| **VMware Harbor** | Container image registry (OCI/Docker, Helm charts) | Registry Manager |

Both run on a **dedicated server** separate from the cluster, managed via Docker Compose.

---

## Hardware Requirements

| Resource | Minimum | Recommended | Notes |
|---|---|---|---|
| CPU | 4 vCPU | 8+ vCPU | Nexus + Harbor + PostgreSQL + Redis |
| RAM | 8 GB | 16+ GB | Harbor + PostgreSQL are memory-hungry |
| Disk | 100 GB | 500+ GB SSD | Image/artifact storage dominates |
| Network | 1 Gbps | 10 Gbps | Push/pull images from build nodes |

---

## Software Requirements

- **OS:** Ubuntu 22.04/24.04 LTS, RHEL 9, Rocky Linux 9, AlmaLinux 9
- **Docker:** 24+
- **Docker Compose:** v2 plugin
- **Python:** 3.10+ (for Ansible execution)
- **Ansible:** installed via bootstrap

---

## Network Requirements

| Service | Port | Protocol | Access From |
|---|---|---|---|
| Nexus UI | 8081 | HTTP/HTTPS | Internal admin CIDR |
| Harbor UI | 443 | HTTPS | Internal admin CIDR |
| Harbor Registry | 443 | HTTPS | Cluster nodes, build CI |
| Harbor Registry API | 443 | HTTPS | Helm, Docker CLI |
| PostgreSQL (internal) | 5432 | TCP | Local only (Docker network) |
| Redis (internal) | 6379 | TCP | Local only (Docker network) |

Firewall: allow 8081 and 443 from admin/worker CIDRs only.

---

## Directory Layout

Created by `ops/bootstrap-op-server.sh` and `deploy-registry.yml`:

```text
/workspace/
├── ansible/              # This repo clone
├── registry/             # Registry manager data
│   ├── nexus-data/       # Nexus persistent data
│   └── harbor/           # Harbor persistent data
├── playbooks/
├── inventory/
└── backups/
```

---

## Deployment Playbook

Run `ops/ansible/deploy-registry.yml` from the operation server:

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-registry.yml \
  --vault-password-file /workspace/.vault_pass \
  -e "registry_server=registry.example.com"
```

Inventory target: add `registry` host under `[registry]` group:

```yaml
all:
  children:
    registry:
      hosts:
        registry-server:
          ansible_host: 10.0.0.30
```

---

## Post-Deployment

### Nexus
- UI: `http://<registry-ip>:8081`
- Default admin: `admin` / `admin123` (change on first login)
- Create repositories: Maven, npm, Helm, raw, Docker (hosted + proxy)

### Harbor
- UI: `https://<registry-ip>` (self-signed cert by default; replace with CA-signed)
- Default admin: `admin` / `Harbor12345` (change on first login)
- Projects: create per team/app; enable content trust, vulnerability scanning

---

## Backup & Restore

### Nexus
```bash
docker compose -f /workspace/registry/nexus/docker-compose.yml exec nexus /bin/sh -c "tar czf /nexus-data/backup-$(date +%F).tar.gz /nexus-data"
```

### Harbor
```bash
docker compose -f /workspace/registry/harbor/harbor.yml down -v
# Restore /workspace/registry/harbor/ from backup
docker compose -f /workspace/registry/harbor/harbor.yml up -d
```

---

## Security

- Replace self-signed TLS certs with CA-signed certs before production
- Enable OIDC/LDAP integration for both Nexus and Harbor
- Set up image vulnerability scanning in Harbor
- Enable content trust (Notary) in Harbor
- Rotate admin passwords from vault
