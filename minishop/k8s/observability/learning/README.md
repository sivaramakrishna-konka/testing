# Learning observability with MiniShop

A study guide: what to learn, in which order, and how to practise each part on MiniShop.
**New to observability?** Read the from-zero concept guide first: `notes/observability/README.md` (16 short
chapters, every term explained, one per day). This page is the hands-on part.
Each module has **concepts**, **where it lives in our setup**, **commands to look inside**, and
**exercises**. Tick the boxes as you go.

What exists today: metrics (Prometheus + Grafana) and logs (Fluent Bit → Logstash → Elasticsearch →
Kibana). Marked *(after day 2)*: needs the apps' `/metrics` endpoints. Marked *(after day 6)*: needs
tracing (OTel Collector + Jaeger).

| URL | What | Login |
|---|---|---|
| http://docker.konka.tech:8080 | the shop | – |
| http://docker.konka.tech:3000 | Grafana | `admin`, password: `./obs.sh password` |
| https://docker.konka.tech:5601 | Kibana | `elastic`, password: `./obs.sh password` |
| Prometheus | `./obs.sh ui prometheus` + `ssh -N -L 9090:127.0.0.1:9090 ec2-user@docker.konka.tech` → http://localhost:9090 | – |

---

## Contents

1. [Foundations: what observability is](#1-foundations-what-observability-is)
2. [Our stack: every component and where it is configured](#2-our-stack-every-component-and-where-it-is-configured)
3. [Metrics flow, component by component](#3-metrics-flow-component-by-component)
4. [PromQL: asking Prometheus questions](#4-promql-asking-prometheus-questions)
5. [Logs flow, component by component](#5-logs-flow-component-by-component)
6. [KQL: searching logs in Kibana](#6-kql-searching-logs-in-kibana)
7. [How to READ a dashboard to find a problem](#7-how-to-read-a-dashboard-to-find-a-problem)
8. [Building Grafana dashboards](#8-building-grafana-dashboards)
9. [Building Kibana dashboards (incl. an errors dashboard)](#9-building-kibana-dashboards-incl-an-errors-dashboard)
10. [Troubleshooting: method and playbook](#10-troubleshooting-method-and-playbook)
11. [Break-and-find drills](#11-break-and-find-drills)
12. [RCA: root cause analysis](#12-rca-root-cause-analysis)
13. [Alerting](#13-alerting)
14. [Traces (after day 6)](#14-traces-after-day-6)
15. [Self-test questions](#15-self-test-questions)

---

## 1. Foundations: what observability is

**Monitoring** = watching things you already know can break ("is CPU above 80%?").
**Observability** = being able to answer *new* questions about your system from the outside, without
shipping new code ("why are only checkouts from user 42 slow since 14:05?").

### The three signals

| Signal | Answers | Example in MiniShop | Tool here |
|---|---|---|---|
| **Metrics** | *Is* something wrong? How much, since when? | order-service memory 700 MiB and rising | Prometheus → Grafana |
| **Logs** | *What exactly* happened? | `payment declined: insufficient funds, order 42` | Fluent Bit → Logstash → Elasticsearch → Kibana |
| **Traces** | *Where* did the time go across services? | checkout 2 s: 1.8 s inside payment-service | OTel → Jaeger *(after day 6)* |

Typical investigation: **metric** says something changed → **trace** shows which service → **logs** of
that service explain why.

### Four ways to decide WHAT to watch

| Method | For | Watch |
|---|---|---|
| **RED** | every service (requests) | **R**ate (requests/s), **E**rrors (failed/s or %), **D**uration (latency, p95/p99) |
| **USE** | every resource (CPU, memory, disk, network) | **U**tilisation (% busy), **S**aturation (queue/throttling), **E**rrors |
| **Four golden signals** (Google SRE) | user-facing systems | latency, traffic, errors, saturation |
| **SLI / SLO** | "is it good enough?" | SLI = a measured number (e.g. % of checkouts under 1 s); SLO = the target (99% of them) |

Rule of thumb: **RED for apps, USE for machines.** Every dashboard and alert you build later is one of these.

- [ ] I can explain metrics vs logs vs traces with a MiniShop example
- [ ] I can say what RED and USE stand for and which one fits a service vs a node

---

## 2. Our stack: every component and where it is configured

```
                ┌──────────── minishop namespace ────────────┐
                │ frontend gateway user product cart order   │
                │ payment notification + mysql postgres ...   │
                └────┬───────────────┬────────────────────────┘
        (scraped)    │ stdout        │
METRICS              │               │                       LOGS
node-exporter ──┐    │               ▼
kubelet/cAdvisor┼─► Prometheus   /var/log/containers/*.log (on each node)
kube-state-     │      │  │            │
 metrics ───────┘      │  └► Alertmanager   Fluent Bit (DaemonSet)
                       ▼                    │ HTTP :8080
                    Grafana                 ▼
                                         Logstash (filter)
                                            │ HTTPS
                                            ▼
                                         Elasticsearch (data stream logs-minishop-kind)
                                            │
                                            ▼
                                         Kibana
```

| Component | Namespace | Configured in | Job |
|---|---|---|---|
| Prometheus Operator | monitoring | `metrics/kube-prometheus-stack.yaml` | turns ServiceMonitor / PrometheusRule objects into Prometheus config |
| Prometheus | monitoring | same (prometheusSpec) | scrapes `/metrics` every 30 s, stores samples, evaluates alert rules |
| node-exporter | monitoring | same | machine metrics (CPU, memory, disk, network) — one per node |
| kube-state-metrics | monitoring | same | Kubernetes *object* state (pod phase, restarts, replicas) |
| kubelet / cAdvisor | (built into each node) | – | *container* usage (CPU, memory per container) |
| Alertmanager | monitoring | same | groups and routes firing alerts |
| Grafana | monitoring | same (grafana:) | dashboards; Prometheus is its data source |
| ECK operator | elastic-system | `logs/eck-operator.yaml` | runs Elasticsearch / Kibana / Logstash from small YAMLs |
| Fluent Bit | logging | `logs/fluent-bit.yaml` | reads container log files, adds pod info, sends to Logstash |
| Logstash | logging | `logs/logstash.yaml` (pipeline inside) | parses / normalises, writes to Elasticsearch |
| Elasticsearch | logging | `logs/elasticsearch.yaml`, `logs/index-template.json` | stores and searches logs |
| Kibana | logging | `logs/kibana.yaml` | search (Discover), charts (Lens), dashboards |

### Exercises

```bash
kubectl get pods -n monitoring -o wide          # which component runs where
kubectl get pods -n logging -o wide
kubectl get elasticsearch,kibana,logstash -n logging    # health as the ECK operator sees it
kubectl get servicemonitors -A                  # what Prometheus is told to scrape
helm list -A                                    # what was installed with helm, which chart version
```

- [ ] I can draw this diagram from memory and say what each box does
- [ ] For each component I know which file configures it

---

## 3. Metrics flow, component by component

**How a number gets onto a Grafana panel:**

1. Something **exposes** metrics as text on an HTTP endpoint (`/metrics`). Example line:
   `container_memory_working_set_bytes{namespace="minishop",pod="cart-service-7d…",container="cart-service"} 1.2e+07`
   — a **metric name**, **labels** in `{}`, a **value**.
2. A **ServiceMonitor** (a Kubernetes object) says "scrape Services with these labels, on this port".
3. The **Prometheus Operator** reads ServiceMonitors and rewrites Prometheus' scrape config.
4. **Prometheus scrapes** every target every 30 s and stores each value with a timestamp (a *time series*).
5. **Rules** run on the data: *recording rules* pre-compute common queries, *alert rules* fire alerts.
6. **Grafana** sends PromQL queries to Prometheus and draws the answers.

### The 4 metric types

| Type | Behaves like | Example | Use it with |
|---|---|---|---|
| Counter | only goes up (resets on restart) | `kube_pod_container_status_restarts_total` | `rate()` / `increase()` — never the raw value |
| Gauge | goes up and down | `container_memory_working_set_bytes` | the value itself, `avg`, `max` |
| Histogram | buckets of durations/sizes | `http_server_requests_seconds_bucket` *(after day 2)* | `histogram_quantile()` for p95/p99 |
| Summary | pre-computed quantiles | (rare in our stack) | read directly |

### Where each kind of metric comes from

| Question | Metric | Exposed by |
|---|---|---|
| CPU / memory of a container | `container_cpu_usage_seconds_total`, `container_memory_working_set_bytes` | kubelet (cAdvisor) |
| pod restarts, phase, ready | `kube_pod_container_status_restarts_total`, `kube_pod_status_phase`, `kube_pod_status_ready` | kube-state-metrics |
| deployment healthy? | `kube_deployment_status_replicas_available` vs `kube_deployment_spec_replicas` | kube-state-metrics |
| killed for memory? | `kube_pod_container_status_last_terminated_reason{reason="OOMKilled"}` | kube-state-metrics |
| machine CPU / memory / disk | `node_cpu_seconds_total`, `node_memory_MemAvailable_bytes`, `node_filesystem_avail_bytes` | node-exporter |
| requests, errors, latency per service | `http_server_requests_seconds_*` (Java), etc. | the apps *(after day 2)* |

### Look inside each component

| Check | How | Healthy looks like |
|---|---|---|
| Is every target scraped? | Prometheus → **Status → Targets** | all **UP**; a DOWN target shows the error (timeout, 404, connection refused) |
| What does an endpoint expose? | `kubectl -n monitoring port-forward svc/kps-kube-state-metrics 8080` then `curl -s localhost:8080/metrics \| head` | plain text lines `name{labels} value` |
| Which ServiceMonitors exist? | `kubectl get servicemonitors -A` | one per scraped component |
| Is a rule firing? | Prometheus → **Alerts**, or Alertmanager UI | only real problems (a few always-firing lab ones like `Watchdog` are normal) |
| Prometheus itself OK? | `kubectl -n monitoring logs prometheus-kps-prometheus-0 -c prometheus --tail=20` | no repeated errors |

- [ ] I can explain the 6 steps from `/metrics` to a Grafana panel
- [ ] I know the difference between a counter and a gauge and why counters need `rate()`
- [ ] I opened Status → Targets and can explain one target line

---

## 4. PromQL: asking Prometheus questions

Practise in Prometheus (**Graph** tab) or Grafana (**Explore**). Each query below works on our cluster now.

| Question | PromQL |
|---|---|
| memory of each MiniShop pod (MiB) | `sum by (pod) (container_memory_working_set_bytes{namespace="minishop", container!=""}) / 1024 / 1024` |
| CPU of each MiniShop pod (cores) | `sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="minishop", container!=""}[5m]))` |
| memory used vs the limit (%) | `100 * sum by (pod) (container_memory_working_set_bytes{namespace="minishop",container!=""}) / sum by (pod) (kube_pod_container_resource_limits{namespace="minishop",resource="memory"})` |
| restarts in the last hour | `increase(kube_pod_container_status_restarts_total{namespace="minishop"}[1h]) > 0` |
| pods not Running | `kube_pod_status_phase{namespace="minishop", phase!="Running"} == 1` |
| deployments missing replicas | `kube_deployment_spec_replicas{namespace="minishop"} - kube_deployment_status_replicas_available{namespace="minishop"} > 0` |
| containers killed for memory | `kube_pod_container_status_last_terminated_reason{reason="OOMKilled"} == 1` |
| free memory on the host (GiB) | `node_memory_MemAvailable_bytes / 1024 / 1024 / 1024` |
| request rate per service *(after day 2)* | `sum by (service) (rate(http_server_requests_seconds_count[5m]))` |
| error % per service *(after day 2)* | `100 * sum by (service) (rate(http_server_requests_seconds_count{status=~"5.."}[5m])) / sum by (service) (rate(http_server_requests_seconds_count[5m]))` |
| p95 latency *(after day 2)* | `histogram_quantile(0.95, sum by (le, service) (rate(http_server_requests_seconds_bucket[5m])))` |

Building blocks to learn: label filters `{a="x", b=~"re.*", c!=""}`, range `[5m]`, `rate` / `increase`,
`sum by (...)`, `avg`, `max`, `topk(3, …)`, arithmetic, comparisons (`> 0` keeps only matching series).

- [ ] I can write "memory per pod" and "restarts in the last hour" without copying
- [ ] I can explain what `[5m]` and `sum by (pod)` do

---

## 5. Logs flow, component by component

**How a log line gets into Kibana:**

| Step | What happens | Config | Look inside |
|---|---|---|---|
| 1. App prints to stdout | e.g. cart-service: `{"level":"INFO","msg":"request","status":503,...}` | the app's logger | `kubectl -n minishop logs deploy/cart-service --tail=5` |
| 2. containerd writes a file | `/var/log/containers/<pod>_<ns>_<container>-<id>.log` on that node, as `<time> stdout F <line>` | kubelet / containerd | `docker exec minishop-worker sh -c 'ls /var/log/containers \| head'` |
| 3. Fluent Bit reads it | `tail` input + `cri` parser, then the `kubernetes` filter adds namespace / pod / container | `logs/fluent-bit.yaml` | `kubectl -n logging logs ds/fluent-bit --tail=20` (look for `error` / `retry`) |
| 4. Fluent Bit sends it | HTTP POST (JSON array) to `minishop-ls-http.logging.svc:8080` | same, `[OUTPUT]` | Fluent Bit metrics: `kubectl -n logging port-forward ds/fluent-bit 2020` → `curl -s localhost:2020/api/v1/metrics` (records in/out, retries, errors) |
| 5. Logstash filters it | parses the app JSON into `app`, fills `message` / `level` / `service` / `trace_id` | `logs/logstash.yaml` (pipeline) | `kubectl -n logging port-forward pod/minishop-ls-0 9600` → `curl -s localhost:9600/_node/stats/pipelines?pretty` (events in / filtered / out) |
| 6. Elasticsearch stores it | data stream `logs-minishop-kind` (indices `.ds-logs-minishop-kind-…`) | `logs/elasticsearch.yaml`, `logs/index-template.json` | `_cluster/health`, `_cat/indices` (see below) |
| 7. Kibana shows it | data view **MiniShop logs** (`logs-minishop-*`) | `logs/kibana.yaml` | Discover |

Elasticsearch from the server (user `elastic`, password from `./obs.sh password`):

```bash
kubectl -n logging port-forward svc/minishop-es-http 9200 &
curl -sk -u elastic:<password> https://localhost:9200/_cluster/health?pretty         # status green?
curl -sk -u elastic:<password> "https://localhost:9200/_cat/indices/.ds-logs-minishop*?v"   # docs growing?
kill %1
```

### Fields you get on every log line

| Field | Example | From |
|---|---|---|
| `@timestamp` | 2026-12-20T10:00:00Z | Fluent Bit (when the line was written) |
| `service` | cart-service | Logstash (container name) |
| `level` | info / warn / error | Logstash (from the app JSON) |
| `message` | request | Logstash (app `msg` / `message`, or the raw line) |
| `trace_id` | 4bf92f35… | Logstash (when the app logs it) |
| `kubernetes.namespace_name`, `.pod_name`, `.container_name`, `.host` | minishop, … | Fluent Bit kubernetes filter |
| `app.*` | `app.status`, `app.path`, `app.ms`, … | the app's own JSON fields (flattened) |
| `log` | the original line | Fluent Bit |

Today Go, Node and Python log JSON; the Java services (gateway, user, order) still print plain text, so
for them only `message` is filled (gateway lines look like `method=GET path=/api/cart service=cart status=200 ms=12`).

### Where logs can get stuck (and how you'd see it)

| Stuck at | Symptom | Where to look |
|---|---|---|
| app | nothing printed | `kubectl logs` of the pod |
| Fluent Bit can't read | no records in | Fluent Bit logs: permission / path errors |
| Fluent Bit can't send | `failed to flush chunk`, `HTTP status=429/5xx` | Fluent Bit logs + its `/api/v1/metrics` retries |
| Logstash can't write | `Retrying failed action {status: 403/400}` | `kubectl -n logging logs minishop-ls-0` |
| Elasticsearch rejects | 403 (permissions), 400 (mapping conflict), 429 (overloaded), disk watermark | ES logs, `_cluster/health`, `_cat/allocation?v` |
| Kibana shows nothing | wrong data view / time range | Discover: time picker, data view name |

Real example from 2026-12-19: Logstash got **403** (its user may only write `logs-*`), so its queue filled
and Fluent Bit got **429**. Read it backwards: 429 at the start of the pipe pointed to a problem further
down. See [module 12](#12-rca-root-cause-analysis) for the RCA.

- [ ] I can name the 7 steps and one command to check each
- [ ] I can explain what a 429 at Fluent Bit tells me about the components after it

---

## 6. KQL: searching logs in Kibana

Kibana → **Discover** → data view **MiniShop logs** → search bar (KQL). Always check the **time picker** (top right).

| Find | KQL |
|---|---|
| one service | `service : "cart-service"` |
| errors everywhere | `level : "error"` |
| errors of one service | `service : "order-service" and level : "error"` |
| warnings or errors | `level : ("warn" or "error")` |
| text in the message | `message : "declined"` |
| gateway requests that failed (plain text) | `service : "gateway" and message : "status=5*"` |
| cart responses with 503 (JSON field) | `app.status : 503` |
| one request through all services | `trace_id : "4bf92f35…"` *(after day 6 for all services)* |
| everything except noise | `not kubernetes.namespace_name : "kube-system"` |

Useful in Discover: add columns (`service`, `level`, `message`), click a value → **+** / **−** to filter
for / against it, the **field list** on the left shows the top 5 values of any field (fast way to see
"which service logs the most errors").

- [ ] I can find all errors of the last 15 minutes and see which service they come from

---

## 7. How to READ a dashboard to find a problem

Dashboards don't tell you the answer; you ask them questions in order. Use this every time:

### The 6 steps

1. **Set the time range** to cover the problem, plus some "normal" time before it (e.g. last 3 h).
2. **Find the change**: where does a line jump, drop, or flatten? Note the **exact time**.
3. **Scope it**: one pod, one service, one node, or everything? (Use the dashboard's variables /
   legend; click one series to isolate it.)
4. **Compare with normal**: is 300 MiB high for this service? Look at yesterday or at the other replicas.
5. **Line up the signals** at that time: did memory rise *before* the restarts? Did errors start at a
   deploy? Did one service's errors come right after another's?
6. **Go one level deeper**: metrics say *what and when* → go to logs (and traces) for *why*.

### Which built-in Grafana dashboard answers what

| Question | Dashboard (Grafana → Dashboards) | Look at |
|---|---|---|
| Is the cluster OK overall? | Kubernetes / Compute Resources / Cluster | CPU / memory requests vs usage |
| Which MiniShop pod uses the most? | Kubernetes / Compute Resources / Namespace (Pods), namespace `minishop` | CPU, memory per pod, vs limits |
| One pod in detail | Kubernetes / Compute Resources / Pod | per-container usage, throttling |
| Is the machine running out? | Node Exporter / Nodes | memory available, disk, load |
| Network trouble? | Kubernetes / Networking / Namespace (Pods) | bytes, dropped packets |
| Is monitoring itself healthy? | Prometheus / Overview | scrape failures, rule evaluation |

### Red flags to recognise

| Pattern on the graph | Usually means |
|---|---|
| memory climbing steadily, then a drop to ~0 | memory leak → OOMKilled → restart |
| memory flat at exactly the limit | at the limit: next spike = OOMKilled |
| CPU flat at the limit + latency up | CPU throttling |
| a line disappears | pod died / was replaced (new pod name = new line) |
| restarts counter steps up | crash loop: check logs of the *previous* container (`kubectl logs --previous`) |
| errors up exactly at a deploy time | the new version (roll back, compare) |
| errors up in service A right after service B | B is A's dependency: start at B |

### The errors dashboard: what to check, in order

1. **Error count over time, split by service** → which service, since when.
2. **Error rate %** (errors ÷ all requests) → 10 errors out of 10 is worse than 10 out of 10 000.
3. **Top error messages** → is it one repeated error (one cause) or many different ones (a dependency down)?
4. **Status codes** (4xx = client side / bad input, 5xx = our side) → 5xx is ours to fix.
5. **Correlate**: same time as restarts / memory / a deploy? → module 10 playbook.
6. **Open one error's details** in Discover → trace_id / request id → follow it through other services.

- [ ] Given a dashboard, I can say what changed, when, and in which pod — before opening logs

---

## 8. Building Grafana dashboards

### Concepts

| Thing | Meaning |
|---|---|
| Dashboard | a page of panels with one time range |
| Panel | one query (or more) + a visualisation |
| Visualisation | Time series (lines), Stat (one big number), Gauge, Bar gauge, Table, Heatmap |
| Variable | a dropdown (e.g. `$namespace`, `$pod`) used inside queries: `{namespace="$namespace"}` |
| Unit / thresholds | bytes, %, seconds; colours at values (green < 70 < orange < 90 < red) |
| Row | a collapsible group of panels |

### Exercise: "MiniShop overview" (with what we have today)

| Row | Panel | Type | Query |
|---|---|---|---|
| Health | Pods running | Stat | `sum(kube_pod_status_phase{namespace="minishop",phase="Running"})` |
| Health | Restarts (1h) | Stat, red if > 0 | `sum(increase(kube_pod_container_status_restarts_total{namespace="minishop"}[1h]))` |
| Health | Deployments not ready | Table | `kube_deployment_spec_replicas{namespace="minishop"} - kube_deployment_status_replicas_available{namespace="minishop"} > 0` |
| Resources | Memory per pod | Time series, unit bytes | `sum by (pod) (container_memory_working_set_bytes{namespace="minishop",container!=""})` |
| Resources | Memory % of limit | Bar gauge, thresholds 70/90 | memory ÷ limit query from module 4 |
| Resources | CPU per pod | Time series | `sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="minishop",container!=""}[5m]))` |
| Host | Free memory | Gauge | `node_memory_MemAvailable_bytes` |
| RED *(after day 2)* | Requests/s, Error %, p95 latency per service | Time series | module 4 queries |

Steps: Dashboards → **New** → **Add visualization** → data source **Prometheus** → write the query →
pick the visualisation → set **unit** and **legend** (`{{pod}}`) → **Save**. Then add a variable:
Dashboard settings → **Variables** → New → Query `label_values(kube_pod_info, namespace)` → use
`$namespace` in every query.

### Keeping dashboards (the server is deleted every night)

Dashboards built in the UI live in Grafana's memory and are lost each night. To keep one:
**Share → Export → Save to file** (JSON), put it in `metrics/dashboards/`, and we load it automatically
with a ConfigMap labelled `grafana_dashboard: "1"` (Grafana's sidecar picks those up). *(We set this up
together the first time you have a dashboard worth keeping.)*

- [ ] I built the overview dashboard with at least 5 panels and a `$namespace` variable
- [ ] I exported it as JSON

---

## 9. Building Kibana dashboards (incl. an errors dashboard)

### Concepts

| Thing | Meaning |
|---|---|
| Data view | which indices to search + the time field (`logs-minishop-*`, `@timestamp`) |
| Discover | read and filter raw log lines |
| Saved search | a Discover query + columns you saved |
| Lens | drag-and-drop charts on fields (bar, line, pie, table, metric) |
| Dashboard | panels (Lens charts, saved searches) with one time range and filter bar |

### Exercise: "MiniShop logs" dashboard

| Panel | Lens type | How |
|---|---|---|
| Log lines over time per service | Bar (stacked), x = `@timestamp`, break down by `service` | shows who is chatty, and spikes |
| Errors over time per service | same, with filter `level : "error"` | when and where errors start |
| Error count (last period) | Metric, filter `level : "error"` | one big number |
| Top error messages | Table, rows = `message` (top 10), metric = count, filter `level : "error"` | one cause or many? |
| Logs per pod | Table, rows = `kubernetes.pod_name` | a single noisy / crashing pod |
| Latest errors | the saved search `level : "error"` with columns service, message | click into details |

Steps: Kibana → **Dashboards** → **Create** → **Create visualization** (Lens) → drag a field → choose the
chart → **Save and return** → **Save** the dashboard. The time picker and the KQL bar at the top apply to all
panels: type `service : "order-service"` there to see the whole dashboard for one service.

Keeping it: **Stack Management → Saved objects → Export** (ndjson file) into `logs/kibana-objects/`;
we import it automatically after install *(set up together, like the Grafana JSON)*.

- [ ] I built the logs dashboard with the 6 panels
- [ ] I can use it to say which service had the most errors in the last hour, and the top message

---

## 10. Troubleshooting: method and playbook

### The method (use it every time, write it down)

1. **Symptom** — what exactly is wrong, for whom, since when? ("checkout returns 500 since 14:05")
2. **Scope** — all users or some? one service or all? one pod or all replicas?
3. **Signals** — metrics (what/when) → logs (why) → traces (where) *(after day 6)*.
4. **Hypothesis** — one possible cause that explains *all* of the symptoms.
5. **Verify** — find evidence that proves or kills it (a log line, a metric, a test).
6. **Fix and confirm** — the symptom is gone in the same graph that showed it.
7. **Record** — timeline + cause + fix (that is your RCA, module 12).

### Kubernetes problems: where to look

| You see | First commands | Metric / log clue |
|---|---|---|
| `CrashLoopBackOff` | `kubectl -n minishop describe pod <p>`, `kubectl -n minishop logs <p> --previous` | restarts counter rising; last log lines before the crash |
| `OOMKilled` | `describe pod` → Last State: Terminated, Reason: OOMKilled | memory at the limit right before; `kube_pod_container_status_last_terminated_reason` |
| `Pending` | `describe pod` → Events (Insufficient memory/cpu, PVC not bound) | node memory full; requests too high |
| `ImagePullBackOff` / `ErrImagePull` | `describe pod` → Events | wrong image name/tag, or image not loaded into kind (`./kind.sh load`) |
| Running but not Ready | `describe pod` → Readiness probe failed | app logs: can't reach its database |
| Service gives 503 / connection refused | `kubectl -n minishop get endpoints <svc>` | no endpoints = no Ready pods behind it |
| everything slow | Node Exporter / Nodes; `kubectl top` (via Grafana) | host memory / CPU saturated |

### MiniShop symptoms: start here

| Symptom | Start at | Why |
|---|---|---|
| can't log in | user-service logs, MySQL pod | auth path: gateway → user-service → MySQL |
| products page empty | product-service logs, MongoDB pod | catalogue comes from Mongo |
| cart doesn't update | cart-service logs (`app.status : 503` = Redis problem) | cart is in Redis |
| checkout fails 500 | order-service logs, then cart / product / payment / Postgres / RabbitMQ | order-service calls all of them |
| checkout 402 | payment-service logs | card declined (expected with test cards!) |
| no confirmation email | notification-worker logs, RabbitMQ queue | async via RabbitMQ |
| 401 everywhere | gateway logs | JWT check fails (expired token / wrong secret) |

### When the observability stack itself breaks

| Symptom | Check |
|---|---|
| Grafana panel "No data" | the query in Explore; Prometheus Targets for that job; time range |
| Prometheus target DOWN | the error on the Targets page; Service/port/path in the ServiceMonitor |
| Kibana shows no new logs | Fluent Bit logs (retry/429?) → Logstash logs (403/400?) → `_cluster/health` |
| Elasticsearch yellow | `_cat/indices?v&health=yellow` (replicas on a single node) |
| Elasticsearch red / read-only | disk: `_cat/allocation?v` (flood-stage watermark at 95% disk) |

- [ ] I can apply the 7 steps to a problem and write each step down

---

## 11. Break-and-find drills

Do these in pairs of roles: one person breaks (or you break it yourself and wait 5 minutes), the other
finds the cause **only with Grafana and Kibana first**, then confirms with kubectl. Undo each drill afterwards.

| # | Break it | Expected signals | Undo |
|---|---|---|---|
| 1 | `kubectl -n minishop scale deploy/payment-service --replicas=0` | checkout fails; order-service errors "payment" in Kibana; pod count drops | `--replicas=1` |
| 2 | `kubectl -n minishop scale statefulset/redis --replicas=0` | cart 503s: `app.status : 503`, `redis error` in cart-service logs | `--replicas=1` |
| 3 | `kubectl -n minishop set resources deploy/order-service --limits=memory=200Mi` | restarts climb, memory at the limit before each drop; Reason **OOMKilled** (kernel) or the JVM's own `OutOfMemoryError` exit — telling these apart is part of the drill | `--limits=memory=768Mi` |
| 4 | `kubectl -n minishop delete pod -l app.kubernetes.io/name=product-service` | short gap, new pod name in graphs, restart of the series | (Kubernetes recreates it) |
| 5 | `kubectl -n minishop set image deploy/cart-service cart-service=minishop-cart-service:nope` | new pod ErrImagePull / ImagePullBackOff; the old pod keeps serving (rolling update) | `kubectl -n minishop rollout undo deploy/cart-service` |
| 6 | pay with card `4000 0000 0000 0002` five times | 402s, `declined` in payment-service logs — **not** an outage (expected business error) | – |
| 7 | `kubectl -n minishop scale statefulset/rabbitmq --replicas=0` | checkout may still succeed but no notifications; order-service publish errors | `--replicas=1` |
| 8 | `kubectl -n logging scale statefulset/minishop-ls --replicas=0` (ECK may restore it) | Kibana stops getting new logs; Fluent Bit retries; the app is fine (observability outage only) | `kubectl apply -f ../logs/logstash.yaml` |

For each drill write: first signal you noticed, time it started, the query that proved the cause.

- [ ] Drills 1–4 done, each found from dashboards before kubectl

---

## 12. RCA: root cause analysis

An RCA explains **what happened, why, and what we change so it doesn't happen again**. It blames
systems and processes, never people.

### Tools

- **Timeline**: every event with a timestamp (first symptom, detection, actions, fix).
- **5 Whys**: ask "why?" until you reach something you can change.
- **Contributing factors**: things that made it worse or slower to find (no alert, missing logs, …).

### Template (copy it for every incident)

```
Title:
Date / duration:
Impact:            who/what was affected, how much
Detection:         how we found out (alert? user? by chance?) and how long that took
Timeline:          hh:mm  event
Root cause:
5 whys:
Contributing factors:
Resolution:        what fixed it
Action items:      [owner] change → prevents / detects it next time
```

### Worked example: our own incident (2026-12-19)

```
Title:        No logs reached Elasticsearch after the first install of the logging stack
Duration:     ~25 min (install ~15:59 → fix applied ~16:30)
Impact:       no MiniShop logs in Kibana; the shop itself was fine
Detection:    by chance: Kibana empty, health yellow; no alert existed
Timeline:     (times approximate)
              15:59 Logstash connected to Elasticsearch, pipeline started
              15:59 first writes rejected: HTTP 403 on index minishop-logs-2026.12.19
              16:00 Logstash queue full → answers Fluent Bit with HTTP 429
              16:08 investigation: Fluent Bit logs (429) → Logstash logs (403)
              16:15 _has_privileges as the Logstash user: logs-* allowed, minishop-logs-* not
              16:30 config changed to data stream logs-minishop-kind, re-installed, logs flow
Root cause:   the Logstash output wrote to an index name outside the permissions of the user ECK creates
5 whys:       Why no logs?          Logstash could not write.
              Why?                  Elasticsearch answered 403 Forbidden.
              Why?                  The ECK Logstash user may only write logs-*, metrics-*, traces-*, logstash-*.
              Why that name?        A custom index name was chosen without checking the role.
              Why not caught?       Config tests checked syntax only, not permissions; no alert on "no new logs".
Contributing: Fluent Bit retried with up to 33-minute waits, so recovery would have been slow;
              health yellow (Kibana system indices) was a distraction from the real problem.
Resolution:   write to the data stream logs-minishop-kind (Elastic's standard naming).
Action items: - retry cap 60 s in Fluent Bit (done)
              - obs.sh sets yellow single-node indices to 0 replicas (done)
              - alert: "no new log documents for 10 min" (todo, module 13)
              - after install, check that documents arrive, not only that pods run (todo, in obs.sh)
```

- [ ] I wrote an RCA for one of my drills using the template

---

## 13. Alerting

- An **alert rule** is a PromQL condition + a duration: fire if `expr` is true `for: 5m`.
- Alert on **symptoms users feel** (errors, latency, service down), not on every cause (CPU 80%).
- Every alert needs: what is wrong, how bad, and a link to the dashboard/runbook.
- **Alertmanager** groups alerts, silences them during maintenance, and sends them (email, Slack, …).

Already there: the kube-prometheus-stack rules (Prometheus → **Alerts**): `KubePodCrashLooping`,
`KubePodNotReady`, `KubeDeploymentReplicasMismatch`, `KubeContainerWaiting`, node disk/memory, …
`Watchdog` always fires on purpose (it proves alerting works).

Exercises: run drill 3 and watch `KubePodCrashLooping` go Pending → Firing; write our own rule as a
`PrometheusRule` (e.g. "a MiniShop deployment has 0 available replicas for 2 min").

- [ ] I watched an alert go Pending → Firing → Resolved during a drill
- [ ] I wrote one PrometheusRule of my own

---

## 14. Traces (after day 6)

To learn then: **trace**, **span**, parent/child, **context propagation** (the `traceparent` header),
sampling, the OTel Collector (receivers → processors → exporters), Jaeger search (by service, operation,
duration, tags like `app.user_id`), and following one `trace_id` from Jaeger into Kibana.

The code side is already in place: the OTel agents in the Java/Node/Python images and the Go code in
`cart-service/tracing.go` (see the main README, "How we instrument").

---

## 15. Self-test questions

Answer out loud, as if explaining to someone else:

1. A user says checkout is slow. Walk through what you check first, second, third.
2. Why do counters need `rate()`? What happens to a counter when a pod restarts?
3. What is the difference between `container_memory_working_set_bytes` and the memory limit, and why does it matter?
4. Fluent Bit logs `HTTP status=429`. What do you check next, and why there?
5. Elasticsearch is yellow on our cluster. Is that a problem? How do you find out why?
6. What is RED, and which three panels would you put on a service dashboard?
7. A pod restarts every 10 minutes. Name two causes and how to tell them apart.
8. Where in our setup is the decision "which fields does a log line have" made?
9. How does a new ServiceMonitor end up as a Prometheus scrape target?
10. Explain our 2026-12-19 logging incident using the RCA template, without notes.
