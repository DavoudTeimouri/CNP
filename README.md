# Cloud-Native Stack Guide

An Ansible-driven guide for building a cloud-native stack on enterprise Linux — control node first, then registry, then infrastructure — step by step, reproducibly, from one server.

## About this repository

**What it is.** A step-by-step build guide plus the automation to execute it. Each step prepares one role on one host, then moves on; you always know exactly what just ran, what it touched, and how to revert it.

**How it works.**

- **One control node does everything.** The *Operation Server* (Step 0) runs every playbook over SSH. Workstations never deploy anything directly.
- **Bootstrap is one script.** `ops/bootstrap-op-server.sh` turns a fresh VM into a control node: checks required repositories first, installs Ansible, sets up vault, workspace, and SSH. No extra user — root via `sudo su -`.
- **Playbooks are role-based.** `os-prep.yml` prepares any server by role; later steps (`deploy-registry.yml`, …) each own one layer. Skippable steps install nothing and just document the conventions later steps consume.
- **Safety by construction.** Preflight checks before installs, prompts before overwrites, timestamped backups, per-task logging with optional fail-fast.
- **Per-host projects.** Whatever a step deploys lives on *that step's host* under `/workspace/projects/<project-name>/` — data, config, logs, and container bind mounts stay host-visible folders. Nothing project-specific is stored on the Operation Server except the guide and playbooks themselves (`/workspace/ansible/`).
- **Offline-capable by design.** Internet-first defaults, internal-mirror presets for OS packages, and tarball-based first installs where a registry must exist before it can serve images.

**Scope today:** Step 0 (Operation Server) and Step 1 (Registry Manager) detailed below; infrastructure layers follow step by step.

## Prerequisites

- Operation server: any supported Debian-family or RedHat-family release (see [Supported operating systems](docs/supported-os.md))
- Root access on operation server via `sudo su -` (no extra user created)
- Reachable repositories on operation server — checked by bootstrap preflight before installing; Internet/default repos unless `PKG_SOURCE=internal` preset (see [Required repositories](docs/step-0-operation-server.md#required-repositories-checked-before-anything-installs))

## Steps

### Step 0: Prepare the Operation Server

Control-node bootstrap, vault, workspace, and OS preparation. Start here — nothing else runs without it.

→ [Step 0 guide](docs/step-0-operation-server.md)

### Step 1: Internal Repository / Registry Manager

Harbor (recommended), Nexus, or Squid proxy — or skip and use an existing registry/Internet. Runs on its own target host; data under `/workspace/projects/<manager>/` there.

→ [Step 1 guide](docs/step-1-registry-manager.md)

### Later steps

Infrastructure layers added step by step on the same model: role prep → checks → pinned deploy → documented use.

## Supported operating systems

Any Debian-family (`apt`) or RedHat-family (`dnf`) release — code branches only on `ansible_os_family`. Full list, current majors, and known exclusions:

→ [Supported operating systems](docs/supported-os.md)

## Support

Open an issue on GitHub for bugs or feature requests.
Last updated: 2025-12-13
