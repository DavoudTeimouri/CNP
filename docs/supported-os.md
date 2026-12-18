# Supported operating systems

Rule: **Debian family (`apt`) or RedHat family (`dnf`)** — bootstrap accepts the listed IDs, then enforces runtime prerequisites. Playbooks branch on `ansible_os_family` and `ansible_pkg_mgr`.

| Family | Accepted IDs | Current releases with default Python ≥3.10 | Verification |
|--------|--------------|---------------------------------------------|--------------|
| Debian | `debian`, `ubuntu`, `linuxmint`, `pop`, `kali`, `raspbian`, `neon`, `elementary`, `mx`, `lmde`, `pardus`, `deepin`, `uos`, `devuan` | Debian 12+/13 · Ubuntu 22.04/24.04/26.04 LTS | apt code path + repo preflight |
| RedHat | `rhel`, `rocky`, `almalinux`, `centos`, `fedora`, `ol`/`oraclelinux`, `amazon`/`amzn`, CloudLinux, openEuler, Alibaba, TencentOS, EuroLinux, Kylin, MiracleLinux, Virtuozzo, XenServer + others in bootstrap case | RHEL/Rocky/Alma/Oracle 10 · current Fedora · Amazon Linux 2023 | dnf code path + `dnf makecache` preflight |

**Ansible prerequisite:** `ansible-core 2.17` requires Python ≥3.10. Bootstrap checks the installed default `python3` and stops before installing Ansible when it is older. RHEL 8 (Python 3.6), RHEL 9 (3.9), and Debian 11 (3.9) therefore need a newer `python3`/`pip` supplied first or a newer OS release; accepting an ID does not bypass this gate.

Not covered (different family/package manager): SUSE/openSUSE (`zypper`), Arch/Manjaro (`pacman`), Alpine (`apk`/OpenRC), Gentoo, NixOS. Add families deliberately.

Notes:

- Base packages differ per family: Debian `vim`, `iproute2`, `openssh-client`, `openssl`; RedHat `vim-enhanced`, `iproute`, `openssh-clients`, `openssl`. `htop`/`yq` are not bootstrap dependencies.
- Docker on RedHat uses Docker CE packages plus the distro-appropriate docker-ce repo (RHEL `rhel`, CentOS/Rocky/Alma/Oracle `centos`, Fedora `fedora`). Amazon Linux uses distro `docker` + `docker-compose` instead. Other RedHat-family distros without a supported Docker CE path fail with an explicit message before writing a repo file; use Podman there.
- Repo-check URLs are explicit: Ubuntu, Mint, Pop!_OS, Neon, and Elementary use Ubuntu; Kali uses Kali; Raspbian uses Raspbian; Devuan uses Devuan; other Debian-family IDs use Debian. RedHat-family Internet preflight uses `dnf makecache` and fails if enabled repos cannot refresh.
- Internal apt mirror codename uses `UBUNTU_CODENAME` (Ubuntu derivatives) then `VERSION_CODENAME`; fallbacks are Ubuntu family `noble`, Debian family `trixie`, Devuan `daedalus`, Kali `kali-rolling`. Set `INTERNAL_MIRROR_KEYRING` for signature verification; otherwise bootstrap warns about `trusted=yes`.
- HAProxy logging adapts to the installed version: HAProxy 1.8 (for example RHEL 8 with a manually supplied newer Python) uses syslog `log 127.0.0.1 local0`; HAProxy ≥1.9 uses stdout/raw logging.
