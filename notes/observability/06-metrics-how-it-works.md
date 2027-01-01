# Day 6 — Metrics III: how a metrics system works

**Why this chapter:** now that you know what metrics are, see how they travel from inside an app to a
graph on your screen. This is exactly what Prometheus + Grafana do for MiniShop.

---

## 1. The journey of a number

```
 1. EXPOSE           2. DISCOVER          3. SCRAPE            4. STORE          5. QUERY / SHOW
 app shows its   →  the system finds  →  it fetches the   →  saves samples  →  dashboards, alerts
 numbers on an      all the apps         numbers every       in a time series
 HTTP page          automatically        30 seconds          database
 (/metrics)
```

## 2. Step 1 — Exposition

An app with metrics serves a plain text page, usually at `/metrics`:

```
# HELP http_requests_total Total HTTP requests.
# TYPE http_requests_total counter
http_requests_total{method="GET",status="200"} 10234
http_requests_total{method="POST",status="500"} 12
# TYPE process_resident_memory_bytes gauge
process_resident_memory_bytes 4.4e+07
```

- The app uses a **client library** to count things (Micrometer for Java, prom-client for Node,
  prometheus_client for Python, client_golang for Go).
- Programs you can't change (databases, Linux itself) get an **exporter**: a small helper that reads
  their stats and exposes them as `/metrics` (node-exporter for machines, mysql-exporter, redis-exporter…).

## 3. Step 2 — Service discovery

Pods come and go, their addresses change. **Service discovery** = the metrics system asks Kubernetes
"which pods exist right now?" and builds its list of **targets** (things to scrape) automatically.
In our setup a **ServiceMonitor** object says "scrape the Services with these labels, on this port".

## 4. Step 3 — Scraping (pull)

Every **scrape interval** (30 s), Prometheus calls each target's `/metrics` and records the values with
the current time. A target that doesn't answer is marked **DOWN** — which is itself useful information.

Pull vs push for metrics:

| Pull (scrape) | Push |
|---|---|
| backend fetches from apps | apps send to the backend |
| backend knows when a target is down | short jobs (a script that runs 5 s) can report before exiting |
| Prometheus | StatsD, OTLP metrics, cloud agents |

## 5. Step 4 — Storage: the time series database (TSDB)

A **TSDB** is a database built for (timestamp, value) pairs: very fast to write, compresses well,
and fast at "give me this series between 10:00 and 11:00". It deletes data older than the **retention** period.

## 6. Step 5 — Querying

You ask questions with a **query language** (Prometheus uses **PromQL**):

| Question | Idea of the query |
|---|---|
| requests per second for each service | rate of the request counter, summed by service |
| memory of each pod | the memory gauge, by pod |
| p95 latency | 95th percentile from the latency histogram |

You don't need the syntax today; just know that **every graph is a query**.

## 7. Rules, alerts, dashboards

- **Recording rule**: a query the system runs regularly and saves as a new metric (to make dashboards fast).
- **Alerting rule**: a query + a condition + a duration: "if error rate > 5% **for 5 minutes**, fire".
- **Alertmanager**: receives fired alerts, groups duplicates, silences them during maintenance, sends
  them to email/Slack/phone.
- **Dashboard** tool (Grafana): runs queries and draws them as panels.

## 8. Where MiniShop fits

```
MiniShop pods, Kubernetes, nodes
   │  /metrics  (kubelet, kube-state-metrics, node-exporter; apps after "day 2")
   ▼
Prometheus  ◄── ServiceMonitors tell it what to scrape (via the Prometheus Operator)
   │  stores 2 days, runs alert rules ──► Alertmanager
   ▼
Grafana  (dashboards: http://docker.konka.tech:3000)
```

| Source | What it exposes |
|---|---|
| **kubelet / cAdvisor** (in every node) | CPU, memory, network **per container** |
| **kube-state-metrics** | the **state of Kubernetes objects**: pod phase, restarts, replicas |
| **node-exporter** | the **machine**: CPU, memory, disk, network |
| **the apps** (after day 2) | requests, errors, latency (**RED**) |

---

## Say it in your own words

1. What is on a `/metrics` page? What's the difference between a client library and an exporter?
2. Why does Prometheus need service discovery in Kubernetes?
3. What happens when a target doesn't answer a scrape?
4. What is an alerting rule made of? What does Alertmanager add?
5. Which component tells you "pod restarted", and which tells you "container memory"?

## Words you learned

exposition, /metrics endpoint, client library, exporter, service discovery, target, ServiceMonitor,
scrape, scrape interval, pull, push, TSDB, retention, query language, PromQL, recording rule, alerting
rule, Alertmanager, kubelet, cAdvisor, kube-state-metrics, node-exporter
