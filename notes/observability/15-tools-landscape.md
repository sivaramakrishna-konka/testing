# Day 15 — The tools landscape

**Why this chapter:** in interviews and at work you'll hear many tool names. Today: which tool does
which job, so you can place any name you hear.

---

## 1. Open-source tools by job

| Job | Tools | One line each |
|---|---|---|
| **Instrumentation** | **OpenTelemetry** | the standard SDKs/agents for traces, metrics, logs |
| **Metrics: collect + store** | **Prometheus** | pull-based metrics database with PromQL; the Kubernetes standard |
| | Thanos, Cortex, **Mimir**, VictoriaMetrics | long-term / large-scale storage for Prometheus data |
| **Metrics: exporters** | node-exporter, kube-state-metrics, mysql/postgres/redis exporters | expose stats of things you can't change |
| **Alert routing** | **Alertmanager** | groups, silences, routes Prometheus alerts |
| **Dashboards** | **Grafana** | dashboards over almost any data source |
| **Log shipping** | **Fluent Bit**, Fluentd, Filebeat, Vector, Promtail/Alloy | read logs on nodes and send them |
| **Log processing** | **Logstash**, Fluentd, Vector | parse and transform logs |
| **Log storage + search** | **Elasticsearch**, OpenSearch, **Loki** | ES/OpenSearch index everything; Loki indexes only labels (cheaper) |
| **Log UI** | **Kibana**, OpenSearch Dashboards, Grafana (for Loki) | search and visualise logs |
| **Tracing backends** | **Jaeger**, Grafana **Tempo**, Zipkin | store and show traces |
| **Pipelines** | **OTel Collector**, Vector, Grafana Alloy | receive, process, route all telemetry |
| **Service mesh views** | Istio + **Kiali** | traffic graph between services (needs a service mesh) |
| **Profiling** | Pyroscope, Parca | which code uses CPU/memory |

## 2. Popular combinations ("stacks")

| Stack | Pieces |
|---|---|
| **kube-prometheus-stack** | Prometheus + Operator + Alertmanager + Grafana + exporters (one Helm chart) |
| **ELK / Elastic Stack** | Elasticsearch + Logstash + Kibana (+ Beats) |
| **EFK** | Elasticsearch + Fluentd/Fluent Bit + Kibana |
| **LGTM (Grafana stack)** | **L**oki (logs) + **G**rafana + **T**empo (traces) + **M**imir (metrics) |
| **OTel-native** | apps → OTel Collector → any backends (like the OpenTelemetry Demo) |

## 3. Commercial / managed (SaaS) tools

| Tool | Known for |
|---|---|
| **Datadog** | all-in-one: metrics, logs, APM, dashboards |
| **New Relic** | APM, full-stack observability |
| **Dynatrace** | automatic discovery, AI-assisted root cause |
| **Splunk** | log search and analytics (very big in enterprises) |
| **Elastic Cloud** | managed Elastic Stack |
| **Grafana Cloud** | managed LGTM |
| **Honeycomb** | high-cardinality event analysis, tracing |
| Cloud-native | **Azure Monitor** (Log Analytics, Application Insights), AWS CloudWatch + X-Ray, Google Cloud Operations |

**APM** (Application Performance Monitoring) = tools focused on request performance and traces inside apps.

Open source vs SaaS: open source = no license fees, full control, **you** run and scale it.
SaaS = quick to start, no operations, but cost grows with data volume.

## 4. What MiniShop uses, and why

| Job | MiniShop | Why this choice |
|---|---|---|
| Metrics | Prometheus (kube-prometheus-stack) | the Kubernetes standard |
| Dashboards | Grafana | works with everything |
| Alerts | Alertmanager | comes with the stack |
| Log shipping | Fluent Bit | light, portable to kops/AKS/EKS |
| Log processing | Logstash | to learn parsing and enrichment |
| Log storage/UI | Elasticsearch + Kibana (via the ECK operator) | the classic, widely used stack |
| Tracing | OpenTelemetry → Jaeger (stored in Elasticsearch) | open standard + popular backend |
| Not now | Kiali | needs Istio |

How to place a new tool name: ask **"which job is it for?"** — instrument, collect/ship, process,
store, query/visualise, or alert. Every tool fits one or more of those boxes.

---

## Say it in your own words

1. Which tools would you use for metrics, logs and traces in an open-source Kubernetes setup?
2. Elasticsearch vs Loki: what's the main difference?
3. What do ELK, EFK and LGTM stand for?
4. What is APM? Name two APM tools.
5. You hear "Vector" in an interview. How do you work out what it does?

## Words you learned

Prometheus, Thanos, Mimir, Alertmanager, Grafana, Fluent Bit, Fluentd, Filebeat, Vector, Logstash,
Elasticsearch, OpenSearch, Loki, Kibana, Jaeger, Tempo, Zipkin, OTel Collector, Kiali, profiling, LGTM,
APM, SaaS, Datadog, New Relic, Dynatrace, Splunk, Azure Monitor, Application Insights
