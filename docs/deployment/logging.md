# Log Shipping to Centralized Log Server (ELK / Seq / Splunk / none)

Centralized log shipping is **fully optional** — you can choose it at deployment time, skip it entirely, or enable/disable it anytime after deployment by running the standalone Filebeat playbook.

## Log Server Types

Set `log_server_type` in `ops/ansible/vars/main.yml`:

| Value | Behavior |
|-------|----------|
| `elk` | Ship to ELK via Filebeat → Logstash/Elasticsearch |
| `seq` | Ship to Seq (enable `output.seq` in `filebeat.yml.j2`) |
| `splunk` | Ship to Splunk HEC (enable `output.splunk` in `filebeat.yml.j2`) |
| `fluentd` | Not implemented (same pattern as Filebeat) |
| `none` | No forwarder installed; logs stay local only (default) |

Default: `none` (logging disabled unless explicitly enabled)

## Variables (all in `ops/ansible/vars/main.yml`)

| Variable | Default | Description |
|----------|---------|-------------|
| `log_server_type` | `none` | elk, seq, splunk, fluentd, none |
| `log_forwarder` | `filebeat` | Forwarder to use |
| `log_forwarder_version` | `8.x` | Filebeat version |
| `log_elk_host` | `elk.example.com` | ELK/Logstash host |
| `log_elk_port` | `9200` | ELK/Logstash port |
| `log_elk_ssl` | `true` | Enable TLS for log shipping |
| `log_elk_username` | `logstash` | Elasticsearch username |
| `log_elk_password` | `changeme` | Elasticsearch password (vault-encrypt) |
| `log_seq_host` | `seq.example.com` | Seq host |
| `log_seq_port` | `5341` | Seq port |
| `log_splunk_hec_host` | `splunk.example.com` | Splunk HEC host |
| `log_splunk_hec_port` | `8088` | Splunk HEC port |
| `log_splunk_hec_token` | `` | Splunk HEC token (vault-encrypt) |
| `log_elk_ca_cert` | `/etc/ssl/certs/ca.crt` | CA cert path |
| `log_elk_client_cert` | `/etc/ssl/certs/client.crt` | Client cert path |
| `log_elk_client_key` | `/etc/ssl/certs/client.key` | Client key path |
| `log_nginx_access_path` | `/var/log/nginx/access.log` | Nginx access log path |
| `log_nginx_error_path` | `/var/log/nginx/error.log` | Nginx error log path |
| `log_keepalived_path` | `/var/log/keepalived/keepalived.log` | Keepalived log path |
| `log_haproxy_path` | `/var/log/haproxy.log` | HAProxy log path |
| `log_docker_path` | `/var/log/docker` | Docker log directory |
| `log_kube_apiserver_path` | `/var/log/kube-apiserver.log` | kube-apiserver log |
| `log_kube_controller_path` | `/var/log/kube-controller-manager.log` | kube-controller-manager log |
| `log_kube_scheduler_path` | `/var/log/kube-scheduler.log` | kube-scheduler log |
| `log_kube_worker_path` | `/var/log/kube-worker.log` | Worker node kubelet log |
| `log_ceph_path` | `/var/log/ceph` | Ceph log directory |
| `log_registry_path` | `/var/log/registry` | Registry (Nexus/Harbor) log directory |
| `fb_conf_dir` | `/etc/filebeat` | Filebeat config directory |
| `fb_log_dir` | `/var/log/filebeat` | Filebeat log directory |
| `log_elastic_apptags` | `cnp,lb,nginx,keepalived` | Tags applied to shipped logs |
| `log_elastic_env` | `offline` | Environment tag |
| `log_elastic_cluster` | `cnp` | Cluster tag |
| `log_elastic_service` | `cnp` | Service name tag |

All TLS cert paths and passwords/tokens are encrypted via ansible-vault in `group_vars/all/vault.yml` and never committed.

## Playbook: `ops/ansible/deploy-filebeat.yml` (standalone)

**This is the only log shipping playbook.** It is not included in any other playbook — it runs independently on all hosts via `hosts: all`.

Installs Filebeat, renders `filebeat.yml` from template, copies TLS certs (when `log_elk_ssl` is true), and starts/enables the Filebeat service.

Template: `ops/ansible/templates/filebeat.yml.j2`
- `filebeat.inputs` — log paths from `log_*_path` vars
- `output.logstash` / `output.elasticsearch` — ELK connection
- `output.kafka` — optional Kafka output
- `output.console` — optional stdout output (debug)
- `output.seq` / `output.splunk` — commented by default
- `processors` — add host/docker/k8s metadata + tags (`logserver_type`, `environment`, `cluster`, `app`, `node`)
- `logging.level` and `logging.files` — controlled by `fb_log_level` and `fb_log_dir`

## Deployment

### Enable at any time (deploy or post-deployment)

From the operation server, run the standalone playbook against all nodes:

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-filebeat.yml \
  --vault-password-file /workspace/.vault_pass
```

Run it against a subset of hosts:

```bash
ansible-playbook -i inventory.yml ops/ansible/deploy-filebeat.yml \
  --limit 'load_balancer' \
  --vault-password-file /workspace/.vault_pass
```

Re-run anytime to apply config changes (e.g., new ELK host, new log paths).

### Disable entirely

Set `log_server_type: "none"` in `ops/ansible/vars/main.yml` and re-run `deploy-filebeat.yml`. Filebeat will not be installed/started on new runs. To remove from already-deployed nodes:

```bash
ansible -i inventory.yml all -m ansible.builtin.systemd \
  -a "name=filebeat state=stopped enabled=no" \
  --vault-password-file /workspace/.vault_pass
```

### Full stack run (logging NOT included automatically)

Log shipping is intentionally **not** part of any component playbook. Run it separately when you want it:

```bash
ansible-playbook -i inventory.yml ops/ansible/os-prep.yml \
  --vault-password-file /workspace/.vault_pass
ansible-playbook -i inventory.yml ops/ansible/bootstrap-cluster.yml \
  --vault-password-file /workspace/.vault_pass
ansible-playbook -i inventory.yml ops/ansible/join-node.yml \
  --vault-password-file /workspace/.vault_pass -e KUBEADM_TOKEN=<token> \
  -e KUBEADM_CA_CERT_HASH=<hash>
ansible-playbook -i inventory.yml ops/ansible/deploy-lb.yml \
  --vault-password-file /workspace/.vault_pass
ansible-playbook -i inventory.yml ops/ansible/deploy-registry.yml \
  --vault-password-file /workspace/.vault_pass
ansible-playbook -i inventory.yml ops/ansible/deploy-ceph.yml \
  --vault-password-file /workspace/.vault_pass

# Enable log shipping separately (optional, anytime):
ansible-playbook -i inventory.yml ops/ansible/deploy-filebeat.yml \
  --vault-password-file /workspace/.vault_pass
```

## Verification

1. Filebeat status: `systemctl status filebeat`
2. Filebeat logs: `journalctl -u filebeat -f`
3. Test log appears in ELK: `http://elk.example.com:9200/_search?q=cnp`
4. Check tags in Kibana: filter by `app:cnp-lb-{{ lb_role }}` and `environment:{{ log_elastic_env }}`

## Notes

- Logging is **per-run** — re-running `deploy-filebeat.yml` with new vars updates config and restarts Filebeat.
- No component playbook depends on Filebeat. Skipping it does not affect any other deployment.
- `log_server_type: "none"` means no forwarder is installed; logs remain local only.
