# Prometheus, Grafana & Node Exporter – Amazon Linux 2023 Lab

**Duration:** 60–90 minutes | **Prerequisite:** All three tools are already installed.

**Objective:** Monitor Linux CPU, memory, disk and network, build dashboards, generate load and test alerts.

## 1. Architecture

![Monitoring architecture](images/architecture.svg)

| Component | Port | Purpose |
|---|---:|---|
| Node Exporter | 9100 | Exposes Linux metrics |
| Prometheus | 9090 | Scrapes and stores time-series metrics |
| Grafana | 3000 | Visualizes metrics and evaluates alerts |
| PromQL | — | Queries Prometheus |

## 2. Verify Amazon Linux 2023 and services

Connect to EC2 from your terminal:

```bash
ssh -i key.pem ec2-user@PUBLIC-IP
cat /etc/os-release
uname -r
sudo systemctl list-unit-files | grep -E 'prometheus|node.exporter|grafana'
```

Amazon Linux 2023 uses DNF and systemd. Installation is already complete; install only missing diagnostic utilities if required.

```bash
sudo dnf install -y procps-ng iproute
```

### EC2 security group

| Port | Source | Purpose |
|---|---|---|
| 22 | Your public IP/32 | SSH |
| 3000 | Your public IP/32 (optional) | Grafana |
| 9090 | Your public IP/32 (optional) | Prometheus |
| 9100 | No inbound rule for same-host monitoring | Node Exporter |

Prefer SSH tunneling instead of opening monitoring ports. Run on your local computer:

```bash
ssh -i key.pem -N -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 -L 9100:127.0.0.1:9100 ec2-user@PUBLIC-IP
```

With the tunnel, use localhost in your browser instead of SERVER-IP. No public monitoring ports are required.

### Check running services

```bash
sudo systemctl status prometheus node_exporter grafana-server
sudo ss -tulnp | grep -E '3000|9090|9100'
curl -s http://localhost:9100/metrics | head
curl http://localhost:9090/-/healthy
curl http://localhost:3000/api/health
```

## 3. Explore Node Exporter

Open `http://localhost:9100/metrics` through the SSH tunnel.

```bash
curl -s localhost:9100/metrics | grep node_cpu_seconds_total
curl -s localhost:9100/metrics | grep node_memory_MemAvailable_bytes
curl -s localhost:9100/metrics | grep node_filesystem_avail_bytes
curl -s localhost:9100/metrics | grep node_network_receive_bytes_total
```

Node Exporter exposes metrics; it does not store history.

## 4. Configure Prometheus

Confirm the actual configuration path before editing (manual installations can differ):

```bash
sudo systemctl cat prometheus
command -v promtool
```

The following example assumes `/etc/prometheus/prometheus.yml`.

```bash
sudo cp /etc/prometheus/prometheus.yml /etc/prometheus/prometheus.yml.lab-backup
sudo vi /etc/prometheus/prometheus.yml
```

Merge the following into the existing configuration; preserve other jobs and avoid duplicate YAML keys.

```yaml
global:
  scrape_interval: 15s
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['localhost:9090']
  - job_name: node
    static_configs:
      - targets: ['localhost:9100']
```

```bash
promtool check config /etc/prometheus/prometheus.yml
sudo systemctl restart prometheus
```

Open `http://SERVER-IP:9090/targets`. Both targets should be UP.

## 5. Practice PromQL

Open `http://SERVER-IP:9090/query` (older versions: `/graph`).

| Operation | Query |
|---|---|
| Availability | `up{job="node"}` |
| CPU cores | `count by(instance)(node_cpu_seconds_total{mode="idle"})` |
| Total RAM | `node_memory_MemTotal_bytes` |
| Available RAM | `node_memory_MemAvailable_bytes` |
| System load | `node_load1` |
| Running processes | `node_procs_running` |
| Blocked processes | `node_procs_blocked` |
| Uptime (hours) | `(time() - node_boot_time_seconds) / 3600` |

CPU usage (%):
```promql
100 - avg by(instance)(rate(node_cpu_seconds_total{job="node",mode="idle"}[1m])) * 100
```
Memory usage (%):
```promql
100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)
```
Root disk usage (%):
```promql
100 * (1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"})
```
Network receive and transmit (bytes/sec):
```promql
rate(node_network_receive_bytes_total{device!="lo"}[5m])
```
```promql
rate(node_network_transmit_bytes_total{device!="lo"}[5m])
```

## 6. Connect Grafana

Open `http://SERVER-IP:3000` → Connections → Data sources → Add new data source → Prometheus.

Set URL to `http://localhost:9090`, scrape interval to 15s, and select Save & test. No authentication is assumed for this local lab only.

## 7. Import a dashboard

Dashboards → New → Import → enter ID **1860** → Load → select Prometheus → Import.

[Official Node Exporter Full dashboard](https://grafana.com/grafana/dashboards/1860-node-exporter-full/)

## 8. Create a custom dashboard

Dashboards → New dashboard → Add visualization → Prometheus. Name it **Linux Monitoring**. Use queries from Step 5.

![Illustrative dashboard](images/dashboard.svg)

| Panel | Visualization | Unit |
|---|---|---|
| CPU, RAM, Disk | Gauge (one each) | Percent (0–100) |
| CPU history | Time series | Percent |
| Network traffic | Time series | Bytes/sec |
| Server status | Stat | Map 0 to DOWN, 1 to UP |
| Uptime | Stat | Hours |

Set refresh to 15s and save.

## 9. Generate CPU load

Use only a dedicated practice server. The following processes stop automatically after 120 seconds.

```bash
for i in $(seq 1 $(nproc)); do
  timeout 120s yes > /dev/null &
done
top
```

Observe the CPU panel. Press `q` to exit top.

![Expected CPU load pattern](images/cpu-load.svg)

## 10. Generate disk activity

```bash
df -h /tmp
TESTFILE=$(mktemp /tmp/monitoring-lab.XXXXXX)
dd if=/dev/zero of="$TESTFILE" bs=1M count=100 conv=fsync
df -h /tmp
rm -f "$TESTFILE"
```

Observe the filesystem containing `/tmp`; it may differ from `/`. Ensure sufficient free space before writing.

## 11. Configure CPU alert

Grafana → Alerting → Alert rules → New alert rule.

| Setting | Value |
|---|---|
| Name | High CPU Usage |
| Data source | Prometheus |
| Query | CPU query from Step 5 |
| Reduce | Last |
| Threshold | Above 80 |
| Evaluation interval | 15s |
| Pending period | 30s |
| Severity | warning |

Save the rule, then repeat Step 9. Configure a contact point and notification policy if notifications are required.

![Alert lifecycle](images/alert-flow.svg)

## 12. Simulate monitoring failure

```bash
sudo systemctl stop node_exporter
```

Wait for a scrape, check `/targets` and query `up{job="node"}`. Expected: 0 (DOWN).

```bash
sudo systemctl start node_exporter
```

Expected after the next successful scrape: 1 (UP). This tests exporter availability, not necessarily host failure.

## 13. Troubleshooting on Amazon Linux

```bash
sudo systemctl is-active prometheus node_exporter grafana-server
sudo systemctl is-enabled prometheus node_exporter grafana-server
sudo systemctl cat node_exporter
lsblk
free -h
```

If local curl succeeds but browser access fails, check the SSH tunnel or EC2 security group, and confirm the service listening address. Do not disable the host firewall or expose Node Exporter publicly. If using a burstable EC2 instance, CPU credits can affect stress-test results.


```bash
sudo journalctl -u prometheus -n 50
sudo journalctl -u node_exporter -n 50
sudo journalctl -u grafana-server -n 50
sudo ss -tulnp
promtool check config /etc/prometheus/prometheus.yml
free -m
df -h
ip -s link
```

## 14. Points to remember

| Concept | Definition |
|---|---|
| Metric | Measurable value |
| Exporter | Exposes metrics |
| Scrape | Pull metrics at intervals |
| Target | Monitored endpoint |
| Counter | Increasing value that can reset |
| Gauge | Value that can increase or decrease |
| PromQL | Prometheus query language |
| TSDB | Time-series database |
| Dashboard | Collection of panels |
| Alert | Evaluated condition that can trigger notifications |

## 15. Cleanup and checklist

- [ ] Verify services and targets.
- [ ] Execute PromQL queries.
- [ ] Import and create dashboards.
- [ ] Generate CPU and disk activity.
- [ ] Test alert and exporter failure.
- [ ] Restore Node Exporter, remove test files and delete the lab alert/dashboard if no longer needed.

**Assumptions:** Amazon Linux 2023 on a single EC2 instance, with all three services already installed using systemd. Service names (for example node_exporter versus node-exporter) and paths may vary; use the discovered names. Amazon Linux 2 uses yum instead of dnf. For separate hosts or containers, replace localhost with reachable private addresses. Restrict ports to trusted networks. Images are original illustrative diagrams, not live screenshots. Installation and actual server execution are outside this lab.


## 16. Final project – Real-time EC2 monitoring and automated alerting

**Scenario:** As a DevOps engineer, monitor an Amazon Linux 2023 EC2 instance, detect resource issues, receive email alerts and verify recovery.

**Duration:** 90 minutes. Use a dedicated lab instance only. Installation is already complete.

### Task 1 – Verify services and targets (10 min)

```bash
sudo systemctl is-active prometheus node_exporter grafana-server
curl -fsS localhost:9090/-/healthy
curl -fsS localhost:3000/api/health
curl -fsS localhost:9100/metrics | head
curl -fsSG localhost:9090/api/v1/query --data-urlencode 'query=up{job="node"}'
```

Open Prometheus → Targets (`http://localhost:9090/targets` through the SSH tunnel). Expected: node target UP (1). If missing, configure Step 4. Use actual service names if different.

### Task 2 – Import and create dashboards (20 min)

1. Grafana → Connections → Data sources → Prometheus → Save & test.
2. Dashboards → New → Import → enter ID **1860** → select Prometheus → Import.
3. Dashboards → New dashboard → Add visualization → Prometheus.
4. Name it **EC2 Monitoring**; create these six panels in code mode.

| Panel | PromQL | Visualization / unit |
|---|---|---|
| CPU | `100 - 100 * avg by(instance)(rate(node_cpu_seconds_total{job="node",mode="idle"}[1m]))` | Gauge / percent |
| RAM | `100 * (1 - node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})` | Gauge / percent |
| Root disk | `100 * (1 - node_filesystem_avail_bytes{job="node",mountpoint="/"} / node_filesystem_size_bytes{job="node",mountpoint="/"})` | Gauge / percent |
| Network RX/TX | `sum by(instance)(rate(node_network_receive_bytes_total{job="node",device!="lo"}[1m]))` and `sum by(instance)(rate(node_network_transmit_bytes_total{job="node",device!="lo"}[1m]))` | Time series / bytes/sec |
| Exporter status | `up{job="node"}` | Stat / 0=DOWN, 1=UP |
| Uptime | `(time() - node_boot_time_seconds{job="node"}) / 3600` | Stat / hours |

Set time range to Last 15 minutes, refresh to 15s and save. Capture a baseline screenshot.

### Task 3 – Configure four alerts (15 min)

Grafana → Alerting → Alert rules → New alert rule. Select Prometheus, enter the corresponding query from Task 2, use Reduce: Last and Threshold as below. Create/select an evaluation group with a 15s interval. Set pending period and severity label, then save each rule.

| Rule | Condition | Pending | Severity |
|---|---|---|---|
| High CPU | CPU above 80% | 1m | warning |
| High Memory | RAM above 80% | 1m | warning |
| Low Disk Space | Root disk above 85% | 1m | critical |
| Node Exporter Down | Exporter status below 1 | 30s | critical |

For resource alerts, set No Data behavior deliberately (for this lab, Normal to avoid duplicate outage alerts; exporter-down handles scrape failure). Keep evaluation errors visible. A removed target or unavailable Prometheus needs separate monitoring.

### Task 4 – Configure email notification (10 min)

For self-hosted Grafana, configure an authorized SMTP relay. Find the actual configuration file using `sudo systemctl cat grafana-server`; the RPM default is `/etc/grafana/grafana.ini`.

```bash
sudo cp /etc/grafana/grafana.ini /etc/grafana/grafana.ini.lab-backup
sudoedit /etc/grafana/grafana.ini
```

Edit the existing SMTP section (replace placeholders with provider settings; do not commit credentials):

```ini
[smtp]
enabled = true
host = smtp.example.com:587
user = SMTP_USERNAME
password = SMTP_PASSWORD
from_address = monitoring@example.com
from_name = EC2 Monitoring
startTLS_policy = MandatoryStartTLS
```

Use a protected configuration or Grafana secret/environment configuration for real credentials. Allow outbound TCP 587 to the relay if restricted.

```bash
sudo systemctl restart grafana-server
sudo journalctl -u grafana-server -n 30 --no-pager
```

Grafana → Alerting → Contact points → Create contact point → Email → enter recipient → Test → Save. Under Notification policies, route lab alerts to this contact point (or select it directly in each rule if supported). Confirm receipt of the test email. SMTP provider access and verified sender/recipient may be required.

### Task 5 – Test CPU, RAM and disk (20 min)

**CPU:** Generate load for 180 seconds, enough to observe the 1-minute pending period.

```bash
for i in $(seq 1 "$(nproc)"); do
  timeout 180s yes >/dev/null &
done
top
```

Press q to exit top. Observe CPU and alert state; load stops automatically.

**RAM:** Check available memory first. Allocate only 64 MiB for 120 seconds using Python 3, if installed. Do not exhaust RAM.

```bash
free -h
python3 -c 'import time; x=bytearray(64*1024*1024); x[::4096]=bytes([1])*(len(x)//4096); time.sleep(120)' &
free -h
```

**Disk:** Check free space first; write a temporary 100 MiB file only if at least 200 MiB is available.

```bash
df -h /tmp
TESTFILE=$(mktemp /tmp/ec2-monitoring.XXXXXX)
dd if=/dev/zero of="$TESTFILE" bs=1M count=100 conv=fsync
df -h /tmp
rm -f "$TESTFILE"
```

Monitor the filesystem containing /tmp (it may be tmpfs rather than root disk). RAM and disk tests may not cross production-style thresholds; temporarily lower their alert thresholds below the observed values to test firing, then restore 80% and 85%. Never fill the disk or exhaust memory.

### Task 6 – Simulate failure and recovery (10 min)

```bash
sudo systemctl stop node_exporter
sleep 60
curl -fsSG localhost:9090/api/v1/query --data-urlencode 'query=up{job="node"}'
sudo systemctl start node_exporter
sleep 20
curl -fsSG localhost:9090/api/v1/query --data-urlencode 'query=up{job="node"}'
```

While stopped, verify target DOWN, alert firing and email delivery (notification grouping can delay email). After restart, verify UP and alert recovery. If necessary allow additional scrape/evaluation intervals.

### Task 7 – Export evidence and clean up (5 min)

Grafana → EC2 Monitoring → Share/Export → Export dashboard JSON (menu names vary by version). Save as `ec2-monitoring.json`.

Submit:
- [ ] Six-panel dashboard and exported JSON.
- [ ] Four alert rules with correct thresholds.
- [ ] Test email and firing/recovery evidence.
- [ ] Screenshots of baseline, high load and recovered state.
- [ ] Brief troubleshooting notes.

Restore Node Exporter, confirm all services are active, remove test files and restore any temporarily changed thresholds. Delete only lab-created alerts/contact points/dashboards if no longer needed. Do not delete shared resources or expose credentials in screenshots or GitHub.

**Success criteria:** All targets UP, dashboard populated, alerts tested, notifications received and recovery verified. Email delivery depends on a working SMTP relay.

### Task 8 – Exact command reference (use alongside Tasks 1–7)

Run these commands on the EC2 instance in Bash. The job name is `node`; adjust it only if your existing Prometheus configuration uses another name.

**1. Verify environment and tools**

```bash
cat /etc/os-release
sudo dnf install -y curl jq python3
sudo systemctl is-active prometheus node_exporter grafana-server
sudo ss -lntp | grep -E ':(3000|9090|9100)\b'
curl -fsS http://localhost:9090/api/v1/targets | jq '.data.activeTargets[] | {job: .labels.job, endpoint: .scrapeUrl, health, lastError}'
```

**2. Run exact PromQL queries from the terminal**

```bash
prom_query() {
  curl -fsSG http://localhost:9090/api/v1/query \
    --data-urlencode "query=$1" | jq '.data.result'
}
prom_query 'up{job="node"}'
prom_query '100 - 100 * avg by(instance)(rate(node_cpu_seconds_total{job="node",mode="idle"}[1m]))'
prom_query '100 * (1 - node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})'
prom_query '100 * (1 - node_filesystem_avail_bytes{job="node",mountpoint="/"} / node_filesystem_size_bytes{job="node",mountpoint="/"})'
prom_query 'sum by(instance)(rate(node_network_receive_bytes_total{job="node",device!="lo"}[1m]))'
prom_query 'sum by(instance)(rate(node_network_transmit_bytes_total{job="node",device!="lo"}[1m]))'
prom_query '(time() - node_boot_time_seconds{job="node"}) / 3600'
```

**3. Verify Grafana data source, dashboards and alert rules using its API**

Create a Grafana service account with appropriate read permissions and a token. Enter the token interactively; do not commit it or paste it into shell history.

```bash
GRAFANA=http://localhost:3000
read -rsp 'Grafana service account token: ' GRAFANA_TOKEN; echo
grafana_get() {
  curl -fsS -H "Authorization: Bearer $GRAFANA_TOKEN" "$GRAFANA/$1"
}
grafana_get api/health | jq .
grafana_get api/datasources | jq '.[] | {name,uid,type,url}'
grafana_get 'api/search?type=dash-db' | jq '.[] | {title,uid}'
grafana_get api/v1/provisioning/alert-rules | jq '.[] | {title,uid,for,ruleGroup}'
```

The provisioning endpoint requires alert-rule read permissions; a 403 indicates insufficient access. Create dashboards and alerts using Tasks 2–3, then rerun these checks.

**4. Generate bounded CPU load and verify**

```bash
for i in $(seq 1 "$(nproc)"); do
  timeout 180s yes >/dev/null &
done
sleep 75
prom_query '100 - 100 * avg by(instance)(rate(node_cpu_seconds_total{job="node",mode="idle"}[1m]))'
wait
sleep 75
prom_query '100 - 100 * avg by(instance)(rate(node_cpu_seconds_total{job="node",mode="idle"}[1m]))'
```

**5. Generate bounded RAM and disk load**

```bash
free -h
if [ "$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)" -ge 262144 ]; then
  python3 -c 'import time; x=bytearray(64*1024*1024); x[::4096]=bytes([1])*(len(x)//4096); time.sleep(120)' &
  RAM_PID=$!
  sleep 20
  free -h
  prom_query '100 * (1 - node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})'
  wait "$RAM_PID"
else
  echo 'Skipping RAM test: insufficient available memory'
fi

df -h /tmp
if [ "$(df -Pk /tmp | awk 'NR==2 {print $4}')" -ge 204800 ]; then
  TESTFILE=$(mktemp /tmp/ec2-monitoring.XXXXXX)
  dd if=/dev/zero of="$TESTFILE" bs=1M count=100 conv=fsync
  df -h /tmp
  sleep 30
  rm -f -- "$TESTFILE"
else
  echo 'Skipping disk test: insufficient free space'
fi
```

**6. Verify outage and recovery**

```bash
sudo systemctl stop node_exporter
sleep 60
prom_query 'up{job="node"}'
sudo systemctl start node_exporter
sleep 30
prom_query 'up{job="node"}'
sudo systemctl is-active node_exporter
```

Expected: 0 during outage, 1 after recovery. Restore the service immediately if interrupted.

**7. Export the dashboard and check final status**

```bash
DASH_UID=$(grafana_get 'api/search?type=dash-db&query=EC2%20Monitoring' | jq -r '[.[] | select(.title=="EC2 Monitoring")][0].uid // empty')
if [ -n "$DASH_UID" ]; then
  grafana_get "api/dashboards/uid/$DASH_UID" | jq '.dashboard | .id=null' > ec2-monitoring.json
  jq -e '.title and (.panels | length > 0)' ec2-monitoring.json
else
  echo 'Create the EC2 Monitoring dashboard first'
fi
sudo systemctl is-active prometheus node_exporter grafana-server
prom_query 'up{job="node"}'
unset GRAFANA_TOKEN
```

Review exported JSON before sharing. SMTP credentials, service account tokens and private infrastructure details must not be committed. SMTP setup and notification tests remain in Task 4 because relay settings depend on the email provider.


### Task 9 – Check Grafana and Prometheus dashboard tabs

Keep the SSH tunnel from Step 2 running. Open Grafana at `http://localhost:3000` and Prometheus at `http://localhost:9090`. Menu names may vary by installed version.

#### A. Grafana – navigate and verify

| Step | Tab / navigation | Action | Expected result |
|---|---|---|---|
| 1 | Home | Open the navigation sidebar | Grafana loads successfully |
| 2 | Connections → Data sources → Prometheus | Check URL `http://localhost:9090`; click Save & test | Successful connection |
| 3 | Explore | Select Prometheus; switch to Code; enter `up{job="node"}`; Run query | Value 1 |
| 4 | Dashboards → Node Exporter Full | Select the node instance and Last 15 minutes | CPU, memory, disk and network graphs |
| 5 | Dashboards → EC2 Monitoring | Open custom dashboard; set refresh to 15s | Six panels populated |
| 6 | Alerting → Alert rules | Expand evaluation group; inspect each rule | Normal before testing |
| 7 | Alerting → Contact points | Open Email contact point; Test | Test email received |
| 8 | Alerting → Notification policies | Check routing to Email contact point | Correct receiver |
| 9 | Alerting → Silences | Check for active silences affecting lab alerts | No unintended silences |
| 10 | Administration → Users and access → Service accounts | Check lab service account if using API | Appropriate permissions |

#### B. Grafana – inspect individual dashboard panels

Open **Dashboards → EC2 Monitoring**. Set time range to **Last 15 minutes** and auto-refresh to **15s**. For each panel, use its menu → Inspect → Data to view returned values, or Edit to inspect its query and unit.

| Panel | What to check | During test |
|---|---|---|
| CPU | Current utilization (%) | Rises during CPU stress |
| RAM | Used memory (%) | May rise during bounded allocation |
| Root disk | Used root filesystem (%) | Changes only if writes affect root filesystem |
| Network RX/TX | Receive/transmit bytes per second | Changes with network activity |
| Exporter status | UP = 1; DOWN = 0 | Changes to DOWN when exporter stops |
| Uptime | Hours since boot | Continues increasing while host stays up |

On Node Exporter Full (dashboard 1860), expand CPU, memory, filesystem and network rows as available. Select the correct instance using dashboard variables. Panel names vary with dashboard revision.

#### C. Prometheus – check tabs

| Tab | URL | Action / expected result |
|---|---|---|
| Query (older versions: Graph) | `http://localhost:9090/query` | Enter `up{job="node"}`; Execute; inspect table and graph |
| Targets | `http://localhost:9090/targets` | Check node endpoint, UP status, last scrape and errors |
| Configuration | `http://localhost:9090/config` | Confirm node job and scrape interval |
| Service Discovery | `http://localhost:9090/service-discovery` | Inspect discovered target labels |
| Rules | `http://localhost:9090/rules` | Inspect Prometheus-native rules if configured |
| Alerts | `http://localhost:9090/alerts` | Inspect Prometheus-native alerts if configured |
| Runtime & Build Information | `http://localhost:9090/status` | Check version, uptime and runtime details |

Grafana-managed alerts are checked in Grafana, not necessarily in Prometheus Rules or Alerts. Older Prometheus versions use `/graph` for queries.

#### D. Live verification – compare tabs during an incident

![Live monitoring failure and recovery workflow](images/live-monitoring-flow.svg)

1. Open Grafana EC2 Monitoring, Grafana Alert rules and Prometheus Targets in separate browser tabs.
2. On the dedicated EC2 lab instance, run:

```bash
sudo systemctl stop node_exporter
sleep 60
curl -fsSG http://localhost:9090/api/v1/query --data-urlencode 'query=up{job="node"}'
```

3. Refresh Prometheus Targets: node DOWN. Grafana exporter status: DOWN. Grafana alert rule: Pending then Alerting/Firing after its configured duration. Check email after the notification grouping delay.
4. Restore immediately:

```bash
sudo systemctl start node_exporter
sleep 30
sudo systemctl is-active node_exporter
curl -fsSG http://localhost:9090/api/v1/query --data-urlencode 'query=up{job="node"}'
```

5. Refresh all tabs: target UP, status 1 and alert eventually Normal/Resolved. Allow extra evaluation time if needed.

**Evidence:** Capture screenshots of Targets UP/DOWN, dashboard panels, alert firing/recovery and test email. Hide tokens, credentials and private infrastructure details.

## 17. Concept understanding – visual reference

### 1. Metric types

![Metric types](images/metrics-types.svg)

**Remember:** Counters accumulate and may reset; gauges can rise or fall. CPU seconds are counters, while available memory is a gauge.

### 2. Prometheus pull model

![Prometheus pull model](images/scrape-flow.svg)

**Remember:** Prometheus initiates HTTP requests; Node Exporter does not push metrics. Samples are stored with timestamps and labels.

### 3. From metric to dashboard

![From metric to dashboard](images/promql-flow.svg)

**Remember:** Use rate on counters before aggregation. The CPU example subtracts average idle utilization from 100%.

### 4. Secure EC2 access

![Secure EC2 access](images/network-access.svg)

**Remember:** Keep monitoring ports private; the SSH tunnel forwards browser traffic to the EC2 loopback interfaces.

### 5. Alert notification pipeline

![Alert notification pipeline](images/alert-notification.svg)

**Remember:** Grafana evaluates the query and routes notifications through policies and contact points. Grouping can delay email.

### 6. Troubleshooting sequence

![Troubleshooting sequence](images/monitoring-troubleshooting.svg)

**Remember:** Work from the exporter upward to isolate failures; a healthy exporter does not guarantee a healthy dashboard.
