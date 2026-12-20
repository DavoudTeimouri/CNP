#!/usr/bin/env python3
"""Assert-based render check for Step 2 HAProxy/Keepalived templates.

Run from repository root:
    python3 ops/ansible/load-balancer-template-check.py
Requires jinja2 (already installed with Ansible). No target hosts needed.
"""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import jinja2

ROOT = Path(__file__).resolve().parents[2]
LB = ROOT / "ops/ansible/load-balancer"
env = jinja2.Environment(keep_trailing_newline=True)
env.filters["regex_replace"] = lambda value, pattern, replacement="": re.sub(pattern, replacement, str(value))

base = {
    "lb_vip_1": "192.0.2.10",
    "lb_vip_2": "192.0.2.11",
    "lb_vrrp_interface_effective": "eth0",
    "lb_vrrp_router_id_1": 51,
    "lb_vrrp_router_id_2": "52",  # string input must render as the same numeric VRID
    "lb_master_vip_1_effective": "lb-01",
    "lb_master_vip_2_effective": "lb-02",
    "lb_vrrp_auth_password": "ChangeM1",
    "lb_haproxy_maxconn": 4096,
    "lb_haproxy_stats_bind": "127.0.0.1",
    "lb_haproxy_stats_port": 8404,
    "lb_haproxy_stats_user": "",
    "lb_haproxy_stats_password": "",
    "lb_haproxy_extra_config": (
        "frontend web_in\n"
        "    bind *:80\n"
        "    default_backend app\n"
        "backend app\n"
        "    balance roundrobin\n"
        "    server app1 192.0.2.31:8080 check\n"
    ),
}


def render(name, host, peer, src_ip, legacy_haproxy=False):
    ctx = dict(
        base,
        inventory_hostname=host,
        lb_peer_ips=[peer],
        lb_vrrp_src_ip_effective=src_ip,
        ansible_default_ipv4={"address": src_ip},
        lb_haproxy_legacy_syslog=legacy_haproxy,
    )
    out = env.from_string((LB / name).read_text()).render(**ctx)
    assert "{{" not in out and "{%" not in out, name
    return out


one = render("keepalived.conf.j2", "lb-01", "192.0.2.22", "192.0.2.21")
two = render("keepalived.conf.j2", "lb-02", "192.0.2.21", "192.0.2.22")
for host, text, own, other, src, peer in (
    ("lb-01", one, "192.0.2.10", "192.0.2.11", "192.0.2.21", "192.0.2.22"),
    ("lb-02", two, "192.0.2.11", "192.0.2.10", "192.0.2.22", "192.0.2.21"),
):
    assert text.count("state MASTER") == 1, host
    assert text.count("state BACKUP") == 1, host
    assert text.count("priority 150") == 1, host
    assert text.count("priority 100") == 1, host
    assert f"router_id {host.replace('-', '_')}" in text, host
    assert "virtual_router_id 51" in text and "virtual_router_id 52" in text
    assert f"        {own} dev eth0" in text, host
    assert f"        {other} dev eth0" in text, host
    assert f"unicast_src_ip {src}" in text, host
    assert f"        {peer}" in text, host
    assert "auth_pass ChangeM1" in text
    assert "pgrep -x haproxy" in text
    assert "weight 75" in text
    assert "weight 0" not in text
    assert "weight -40" not in text

ha = render("haproxy.cfg.j2", "lb-01", "192.0.2.22", "192.0.2.21")
assert "maxconn 4096" in ha
assert "log stdout format raw local0" in ha
assert "bind 127.0.0.1:8404" in ha
assert "stats auth" not in ha
assert "frontend web_in" in ha and "default_backend app" in ha
assert "backend app" in ha and "server app1 192.0.2.31:8080 check" in ha
ha_legacy = render("haproxy.cfg.j2", "lb-01", "192.0.2.22", "192.0.2.21", legacy_haproxy=True)
assert "log 127.0.0.1 local0" in ha_legacy
assert "log stdout" not in ha_legacy
print("OK: VIP ownership, normalized VRIDs, per-host peers, weight 75, modern + HAProxy 1.8 logging")

# Optional native validators when binaries exist; skipped binaries are reported,
# never treated as a pass. This catches real HAProxy/Keepalived syntax errors.
with tempfile.TemporaryDirectory(prefix="cnp-lb-render-") as tmp:
    tmp = Path(tmp)
    configs = {
        "haproxy-modern.cfg": ha,
        "haproxy-legacy.cfg": ha_legacy,
        "keepalived-lb01.conf": one,
        "keepalived-lb02.conf": two,
    }
    for name, text in configs.items():
        (tmp / name).write_text(text)
    if shutil.which("haproxy"):
        for name in ("haproxy-modern.cfg", "haproxy-legacy.cfg"):
            result = subprocess.run(
                ["haproxy", "-c", "-f", str(tmp / name)],
                text=True, capture_output=True,
            )
            assert result.returncode == 0, f"{name}: {result.stdout}\n{result.stderr}"
        print("OK: haproxy -c accepted modern and legacy configs")
    else:
        print("SKIP: haproxy binary unavailable")
    if shutil.which("keepalived"):
        for name in ("keepalived-lb01.conf", "keepalived-lb02.conf"):
            result = subprocess.run(
                ["keepalived", "--config-test", "-f", str(tmp / name)],
                text=True, capture_output=True,
            )
            assert result.returncode == 0, f"{name}: {result.stdout}\n{result.stderr}"
        print("OK: keepalived --config-test accepted both host configs")
    else:
        print("SKIP: keepalived binary unavailable")
