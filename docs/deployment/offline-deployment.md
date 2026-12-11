# Offline Deployment Workflow

This document describes how to deploy the Cloud-Native Stack (CNP) in offline
environments where target servers have no internet access.

## Architecture

```
Internet-connected host (build machine)
    |
    | crane pull / skopeo copy
    v
Harbor registry (on separate registry server)
    |
    | target nodes pull from Harbor
    v
Kubernetes worker nodes (no internet)
```

```
Internet-connected host (package mirror)
    |
    | rsync / apt-mirror / createrepo
    v
Nexus repository (on separate registry server)
    |
    | apt/dnf/yum via Squid proxy (port 3128)
    v
Target nodes (no internet)
```

## Phase 0: On the Internet-Connected Build Host

This phase runs on a machine WITH internet access. It pre-stages everything
needed for offline deployment.

### Container images

```bash
# Pull images from public registries
crane pull sonatype/nexus3:3.66.0 nexus-3.66.0.tar
crane pull goharbor/harbor-core:2.11.0 harbor-core-2.11.0.tar

# Load and push to local Harbor
docker load -i nexus-3.66.0.tar
docker tag sonatype/nexus3:3.66.0 harbor.example.com/nexus/nexus3:3.66.0
docker push harbor.example.com/nexus/nexus3:3.66.0
```

Alternative using `skopeo` (no daemon needed):

```bash
skopeo copy docker://sonatype/nexus3:3.66.0 \
  docker://harbor.example.com/nexus/nexus3:3.66.0 \
  --dest-tls-verify=false
```

### OS packages

Mirror package repositories to Nexus:

```bash
# Ubuntu/Debian
apt-mirror

# RHEL/Rocky/AlmaLinux
reposync --repoid=base --download_path=/workspace/nexus/rpms/
createrepo /workspace/nexus/rpms/
```

Then sync mirrored content to Nexus hosted repositories.

## Phase 1: Operation Server Bootstrap (offline-capable)

Run `ops/bootstrap-op-server.sh` on the operation server.

Installed packages are **all from standard distro repositories** (no GitHub
downloads):

| Package | Source | Purpose |
|---------|--------|---------|
| ansible-core, ansible | distro / pip | Configuration management |
| squid | distro | Caching proxy for package/registry traffic |
| yq | distro | YAML processor |
| python3, pip3 | distro | Python runtime |
| git, curl, wget, jq | distro | Core utilities |

Configure target nodes to use Squid as an HTTP/HTTPS proxy:

```bash
export http_proxy=http://<op-server-ip>:3128
export https_proxy=http://<op-server-ip>:3128
```

## Phase 2: OS Preparation on Target Nodes

```bash
sudo -iu ops
cd /workspace/ansible
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
```

The `os-prep.yml` playbook installs packages via apt/dnf. In offline mode,
configure each target node's package manager to point at the Nexus repository
mirror instead of public mirrors.

### Example: Ubuntu offline apt sources

`/etc/apt/sources.list.d/nexus.list`:

```
deb http://nexus.example.com/repository/ubuntu-22.04/ jammy main restricted universe multiverse
deb http://nexus.example.com/repository/ubuntu-22.04/ jammy-updates main restricted universe multiverse
deb http://nexus.example.com/repository/ubuntu-22.04/ jammy-security main restricted universe multiverse
```

### Example: RHEL/Rocky/AlmaLinux offline dnf repos

`/etc/yum.repos.d/nexus.repo`:

```
[nexus-baseos]
name=Nexus BaseOS
baseurl=http://nexus.example.com/repository/rhel-9-baseos/
gpgcheck=1
gpgkey=http://nexus.example.com/security/keys/RPM-GPG-KEY-redhat-release
enabled=1
```

## Phase 3: Registry Manager Deployment

Deploy Nexus + Harbor on the separate registry server:

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-registry.yml \
  --vault-password-file /workspace/.vault_pass
```

Docker Compose files are pre-copied to the registry server:

- `ops/ansible/registry/nexus/docker-compose.yml`
- `ops/ansible/registry/harbor/docker-compose.yml`

## Phase 4: Kubernetes Bootstrap

Control plane:

```bash
ansible-playbook -i inventory.yml ops/ansible/bootstrap-cluster.yml \
  --vault-password-file /workspace/.vault_pass
```

Worker nodes:

```bash
ansible-playbook -i inventory.yml ops/ansible/join-node.yml \
  -e "kube_token=<token>" \
  -e "kube_cert_hash=<hash>" \
  --vault-password-file /workspace/.vault_pass
```

Container images for Kubernetes components are pulled from the local Harbor
registry, not from docker.io or quay.io.

Configure each node's container runtime (`containerd` or `docker`) to trust
the local Harbor CA cert and use Harbor as a mirror:

```toml
# /etc/containerd/certs.d/harbor.example.com/hosts.toml
server = "https://harbor.example.com"

[host."http://harbor.example.com"]
  capabilities = ["pull", "resolve"]
```

## Phase 5: Verification

```bash
# Verify Squid is reachable from target nodes
curl -I http://<op-server-ip>:3128

# Verify Harbor is reachable
docker login harbor.example.com

# Verify Nexus is reachable
curl -I http://nexus.example.com:8081

# Verify cluster
kubectl get nodes
kubectl get pods -A
```

## Offline Environment Checklist

- [ ] Build host has internet access for initial staging
- [ ] Harbor registry deployed and reachable from all target nodes
- [ ] Nexus repository deployed and reachable from all target nodes
- [ ] Container images pre-pulled and pushed to Harbor
- [ ] OS packages mirrored to Nexus
- [ ] Squid proxy configured on operation server (port 3128)
- [ ] Target nodes configured to use Squid proxy
- [ ] Target nodes configured to use Nexus for package repos
- [ ] Harbor CA cert installed on all target nodes
- [ ] Container runtime configured with Harbor mirror
- [ ] Vault password file at `/workspace/.vault_pass` (chmod 600)
- [ ] ops SSH key distributed to all target nodes
