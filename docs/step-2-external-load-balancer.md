# Step 2: External Load Balancer

HAProxy + Keepalived on at least two servers, with two VRRP virtual IPs. Backends/purposes are added later through HAProxy configuration snippets.

## Architecture

```text
                 clients use both VIPs (DNS or explicit endpoints)
                                      │
                       ┌──────────────┴──────────────┐
                       │                             │
                 VIP 1: 192.0.2.10             VIP 2: 192.0.2.11
                 preferred: lb-01               preferred: lb-02
                       │                             │
                ┌──────┴──────┐               ┌──────┴──────┐
                │ lb-01       │  VRRP unicast │ lb-02       │
                │ HAProxy     │◄─────────────►│ HAProxy     │
                │ Keepalived  │               │ Keepalived  │
                └─────────────┘               └─────────────┘
```

- **VIP 1** normally lives on `lb-01` (priority 150); **VIP 2** normally lives on `lb-02`.
- Both nodes run HAProxy and are ready to serve. This is **active/active across two VIPs**, not one VIP simultaneously owned by two nodes (VRRP cannot do that).
- If one node or HAProxy fails, the surviving node takes over the failed VIP. When the node recovers, the preferred owner takes its VIP back.
- Keepalived uses **unicast VRRP**; no multicast requirement. Hosts must share a Layer-2 network/VRRP-capable path. VRRP protocol number 112 must be allowed between the nodes.
- No frontend/backend is configured by default. HAProxy only exposes a local stats listener until you add a purpose.

## Requirements

1. At least two Linux servers in the `external_load_balancer` inventory group.
2. Root or sudoer SSH access from the Operation Server; `become: yes` is already set.
3. Two unused IPv4 addresses on the same L2 segment as the LB interface.
4. `ansible_host` for every LB host must be an **IP address**, not a DNS name (used for unicast VRRP peers).
5. Package repositories reachable (Internet or your configured mirror). No Docker/Podman runtime is needed.

Take a VM snapshot or backup before changing production network configuration. Do not reuse VIPs already assigned elsewhere.

## Inventory example

```yaml
all:
  children:
    external_load_balancer:
      vars:
        ansible_user: root
      hosts:
        lb-01:
          ansible_host: 192.0.2.21
        lb-02:
          ansible_host: 192.0.2.22
```

Group order determines the default preferred owners: `group[0]` gets VIP 1 and `group[1]` gets VIP 2. Override with `lb_vrrp_master_vip_1` / `lb_vrrp_master_vip_2` (inventory hostnames).

## Inputs

Set in `ops/ansible/vars/load-balancer.yml`, inventory/group vars, or `-e`:

| Variable | Default | Purpose |
|----------|---------|---------|
| `lb_group_name` | `external_load_balancer` | Inventory group to configure |
| `lb_vip_1`, `lb_vip_2` | empty (required) | Two distinct IPv4 VIPs |
| `lb_vrrp_interface` | auto-detected | Interface for VIPs (e.g. `eth0`) |
| `lb_vrrp_src_ip` | auto-detected | VRRP source IP; set explicitly when using a non-default interface |
| `lb_vrrp_router_id_1`, `lb_vrrp_router_id_2` | `51`, `52` | Distinct VRRP router IDs (1–255) |
| `lb_vrrp_master_vip_1`, `lb_vrrp_master_vip_2` | group[0]/group[1] | Preferred master hostname overrides |
| `lb_vrrp_auth_password` | empty | Optional 1–8 alphanumeric VRRP PASS password |
| `lb_config_overwrite` | `prompt` | `yes`, `no`, or `prompt` before replacing configs |
| `lb_haproxy_maxconn` | `4096` | Global connection limit |
| `lb_haproxy_stats_bind` / `lb_haproxy_stats_port` | `127.0.0.1` / `8404` | Stats listener (local by default) |
| `lb_haproxy_stats_user` / `lb_haproxy_stats_password` | empty | Optional stats auth; set both or neither |
| `lb_haproxy_extra_config` | empty | Future frontends/backends appended verbatim |
| `lb_packages` | family map | `haproxy`, `keepalived`, `procps(-ng)` |

VRRP passwords are optional and limited to Keepalived's 8-character PASS format. VIPs, peers, source, and stats bind require full IPv4 syntax plus octets 0–255. VRIDs are normalized to integers before comparison/rendering. Stats bind must be IPv4, maxconn must be positive, stats port 1–65535, and stats credentials must not contain config-breaking whitespace (or `:` in the username). Stats stay localhost unless deliberately secured and exposed.

## Prepare the hosts

Run the role wrapper on the whole group. It imports common prep, installs HAProxy/Keepalived/procps, and applies only role sysctl (`ip_nonlocal_bind=1`). Kernel forwarding stays off; HAProxy reverse proxying does not need it. Services are **not** started by prep.

```bash
ansible-playbook -i inventory.yml -l external_load_balancer \
  ops/ansible/os-prep-external-load-balancer.yml
```

Common prep applies its usual baseline (chrony, optional updates, base packages, service hygiene, swap/SELinux settings, read-only SSH report). No container runtime is installed by this role.

## Deploy

Preview first. VIPs are mandatory; the playbook refuses to run without them or with fewer than two group members.

```bash
# Check mode (does not render files or restart services):
ansible-playbook -i inventory.yml -l external_load_balancer \
  ops/ansible/deploy-external-load-balancer.yml \
  -e lb_vip_1=192.0.2.10 -e lb_vip_2=192.0.2.11 --check --diff

# Real run; existing configs prompt before overwrite:
ansible-playbook -i inventory.yml -l external_load_balancer \
  ops/ansible/deploy-external-load-balancer.yml \
  -e lb_vip_1=192.0.2.10 -e lb_vip_2=192.0.2.11

# Non-interactive overwrite control and optional VRRP auth:
ansible-playbook -i inventory.yml -l external_load_balancer \
  ops/ansible/deploy-external-load-balancer.yml \
  -e lb_vip_1=192.0.2.10 -e lb_vip_2=192.0.2.11 \
  -e lb_config_overwrite=yes -e lb_vrrp_auth_password=<vrrp-auth-password>
```

The playbook:

1. Validates group size, full IPv4 syntax and octets, normalized distinct VRRP router IDs, preferred masters, interface/source, peers, HAProxy numeric/listener/credential inputs, and overwrite mode **before any directory or config changes**.
2. Verifies `haproxy` and `keepalived`, reads the HAProxy version, and selects compatible logging: HAProxy 1.8 uses `log 127.0.0.1 local0`; HAProxy ≥1.9 uses `log stdout format raw local0`.
3. Stats and prompts before replacing `/etc/haproxy/haproxy.cfg` and `/etc/keepalived/keepalived.conf`; prompt answers must be exactly `yes` or `no`.
4. Renders candidates to `/etc/haproxy/.haproxy.cfg.cnp.tmp` and `/etc/keepalived/.keepalived.conf.cnp.tmp` on the same filesystem as the live configs.
5. Runs `haproxy -c` and `keepalived --config-test` on the **candidate** files. Invalid candidates never replace live configs; `always` cleanup removes temporary files.
6. Valid candidates are copied atomically into place with timestamped backups, then services start/restart through handlers.

## Verify

Repository self-check (no target hosts needed):

```bash
python3 ops/ansible/load-balancer-template-check.py
# OK: VIP ownership, normalized VRIDs, per-host peers, weight 75, modern + HAProxy 1.8 logging
# OK: haproxy -c accepted modern and legacy configs        (when haproxy installed)
# OK: keepalived --config-test accepted both host configs (when keepalived installed)
```

On each LB node:

```bash
ip addr show dev eth0
systemctl status haproxy keepalived
haproxy -c -f /etc/haproxy/haproxy.cfg
curl http://127.0.0.1:8404/stats
journalctl -u keepalived -n 50 --no-pager
```

Expected initial state:

- `lb-01` owns VIP 1 and is BACKUP for VIP 2.
- `lb-02` owns VIP 2 and is BACKUP for VIP 1.
- `ip addr` shows only the VIP(s) currently owned by that node.

Failover test (stop HAProxy or the node on the VIP 1 owner, then check the peer):

```bash
# On lb-01:
systemctl stop haproxy
# On lb-02, after a few seconds:
ip addr show dev eth0
# VIP 1 should appear on lb-02. Restore with:
systemctl start haproxy
```

Test one VIP at a time and restore service before testing the other. Keepalived's HAProxy check (`pgrep -x haproxy`) uses `weight 75`: a failed check drops that VRRP instance priority below the peer (150→75 vs 100), so the peer takes the VIP; when HAProxy returns, priority goes back to 150 and the preferred owner preempts.

## Add purposes later

`lb_haproxy_extra_config` is appended verbatim to `haproxy.cfg`. Put larger snippets in inventory/group vars rather than a long command line. Example HTTP backend:

```yaml
lb_haproxy_extra_config: |
  frontend web_in
      bind *:80
      mode http
      default_backend web_servers

  backend web_servers
      mode http
      balance roundrobin
      option httpchk GET /healthz
      server app1 192.0.2.31:8080 check
      server app2 192.0.2.32:8080 check
```

For TCP services, use `mode tcp` and `option tcp-check` or plain `check`. Both VIPs can point to the same or different frontends; DNS/client distribution decides which VIP each client uses. Open only the frontend ports you actually configure on the host firewall/cloud security group.

After changing the snippet:

```bash
ansible-playbook -i inventory.yml -l external_load_balancer \
  ops/ansible/deploy-external-load-balancer.yml \
  -e lb_vip_1=192.0.2.10 -e lb_vip_2=192.0.2.11 -e lb_config_overwrite=yes
haproxy -c -f /etc/haproxy/haproxy.cfg
```

## Files, backups, and troubleshooting

- HAProxy: `/etc/haproxy/haproxy.cfg` (0640), `/var/lib/haproxy/admin.sock`.
- Keepalived: `/etc/keepalived/keepalived.conf` (0600).
- Existing configs are never silently overwritten in `prompt` mode. Atomic install tasks use `backup: yes`, so replaced configs get timestamped sibling backups (e.g. `haproxy.cfg.<timestamp>`). Keep VM snapshots too; this step does not create a project data directory because HAProxy/Keepalived are OS services.
- Candidate configs are validated before live replacement. A failed validator leaves the live files unchanged and removes temporary candidates; backups are created only for validated replacements.
- VIP not appearing: check interface name, unused IP, VRRP router IDs, peer IPs, protocol 112/network policy, and `journalctl -u keepalived`.
- HAProxy not proxying yet is expected: add a frontend/backend first.
- Revert: restore the timestamped backup (or your saved `haproxy.cfg`/`keepalived.conf`), then `systemctl restart haproxy keepalived`.
