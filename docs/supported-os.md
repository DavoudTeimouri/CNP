# Supported operating systems

<!-- Supported OS guide. Description/usage live in README.md; this file is the full detail for this step. -->

Rule: **Debian family (`apt`) or RedHat family (`dnf`)** — bootstrap accepts any matching `ID` in `/etc/os-release`; playbooks branch only on `ansible_os_family` (`Debian`/`RedHat`) + `ansible_pkg_mgr`. No per-release code paths.

| Family | Accepted `ID`s | Current majors (Dec 2026) | Verified |
|--------|----------------|---------------------------|----------|
| Debian | `debian`, `ubuntu`, `linuxmint`, `pop`, `kali`, `raspbian`, `neon`, `elementary`, `mx`, `lmde`, `pardus`, `deepin`, `uos`, `devuan` | Debian 13 · Ubuntu 26.04 LTS / 24.04 LTS | Code path (apt) + repo-check |
| RedHat | `rhel`, `rocky`, `almalinux`, `centos`, `fedora`, `ol`/`oraclelinux`, Amazon Linux, CloudLinux, openEuler, Alibaba, TencentOS, EuroLinux, Kylin, MiracleLinux, Virtuozzo, XenServer + others in bootstrap case | RHEL/Rocky/Alma 10 · Oracle 10 · Fedora 45 · Amazon Linux 2023 | Code path (dnf) + repo-check |

Not covered (different family/package manager — bootstrap stops with Unsupported OS): SUSE/openSUSE (`zypper`), Arch/Manjaro (`pacman`), Alpine (`apk`/OpenRC), Gentoo, NixOS. Add families deliberately, not by widening claims.

Notes:

- Base packages differ per family: Debian `vim`, `iproute2`, `htop`; RedHat `vim-enhanced`, `iproute`, no `htop`/`yq` by default (may need EPEL).
- Docker on RedHat uses Docker CE packages (`docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-compose-plugin`) plus the docker-ce repo added by runtime prep (RHEL proper uses the `rhel` repo path; CentOS/Rocky/Alma/Oracle use `centos`; Fedora uses `fedora`). Amazon Linux uses distro `docker` + `docker-compose` packages instead — no docker-ce repo. Other RedHat-family distros (openEuler, Alibaba, TencentOS, Kylin, MiracleLinux, Virtuozzo, XenServer, CloudLinux) have no Docker CE path and fail with an explicit unsupported-distro message before writing a broken repo file — use Podman there.

- Ubuntu derivatives (Mint, Pop!_OS, Kali…) use the Ubuntu-family repo-check URL; Debian derivatives use Debian's.
- Internal apt mirror codename comes from `VERSION_CODENAME`; Debian fallback is its pretty codename, others fallback `noble` — point `INTERNAL_MIRROR_URL` at a mirror serving your codename.
