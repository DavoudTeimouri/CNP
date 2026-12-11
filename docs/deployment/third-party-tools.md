# Third-Party Tools & External Dependencies

This document lists all third-party tools and external dependencies used by the
CNP project. The preference is for **standard distro packages**. Any tool
sourced from a third-party GitHub repository is listed here with its purpose.

## Standard Distro Packages (Preferred)

These are installed from the OS package manager and are the default choice:

| Package | Distro Source | Purpose |
|---------|---------------|---------|
| ansible-core | distro / pip | Configuration management |
| ansible | distro / pip | Configuration management |
| squid | distro | Caching HTTP/HTTPS proxy |
| yq | distro | YAML processor |
| python3 | distro | Python runtime |
| python3-pip | distro | Python package installer |
| python3-venv | distro | Python virtual environments |
| git | distro | Version control |
| curl | distro | HTTP client |
| wget | distro | HTTP/FTP client |
| jq | distro | JSON processor |
| vim | distro | Text editor |
| tmux | distro | Terminal multiplexer |
| htop | distro | Process viewer |
| bash-completion | distro | Shell completion |
| sudo | distro | Privilege escalation |
| openssl | distro | Cryptography / vault password generation |

## Third-Party GitHub Repositories

| Repository | Purpose | Used In | Install Method |
|------------|---------|---------|----------------|
| None | — | — | — |

**Note:** As of this document, no third-party GitHub repositories are used as
install sources. The `yq` binary was previously downloaded from
`https://github.com/mikefarah/yq/releases` but has been replaced with the
distro package (`apt-get install yq` / `dnf install yq`) to avoid external
GitHub dependencies in offline environments.

## Container Images (Pre-pulled to Harbor)

| Image | Registry | Purpose |
|-------|----------|---------|
| sonatype/nexus3:3.66.0 | Harbor (local) | Repository manager |
| goharbor/harbor-core:2.11.0 | Harbor (local) | Registry manager |
| goharbor/harbor-portal:2.11.0 | Harbor (local) | Harbor UI |
| goharbor/harbor-jobservice:2.11.0 | Harbor (local) | Harbor job service |
| goharbor/harbor-registry:2.11.0 | Harbor (local) | Harbor registry |
| goharbor/harbor-trivy:2.11.0 | Harbor (local) | Vulnerability scanning |
| goharbor/redis:2.11.0 | Harbor (local) | Cache |
| goharbor/postgresql:2.11.0 | Harbor (local) | Database |
| goharbor/harbor-database:2.11.0 | Harbor (local) | DB migration |
| goharbor/harbor-webhook:2.11.0 | Harbor (local) | Webhooks |

## Offline Tooling for Image Transfer

These tools are used on an **internet-connected build host** to stage images
and packages before transferring them to the offline environment:

| Tool | Source | Purpose |
|------|--------|---------|
| crane | distro or GitHub (google/go-containerregistry) | Push/pull OCI images |
| skopeo | distro | Copy images between registries |
| docker | distro | Load/save image tarballs |
| apt-mirror | distro | Mirror Debian/Ubuntu repos |
| reposync | distro | Mirror RHEL-based repos |
| createrepo | distro | Create RPM repository metadata |

## Adding a New Third-Party Tool

If a new tool from a third-party GitHub repository is needed:

1. Add it to this document with repository URL, purpose, and install method.
2. Prefer distro packages over GitHub releases when available.
3. For offline environments, download the tool on an internet-connected host,
   transfer it via USB/internal network, and install from local file.
4. Document any configuration changes required for offline operation.
