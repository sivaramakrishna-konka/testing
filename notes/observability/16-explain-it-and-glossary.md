# Day 16 — Explaining it to others + glossary

**Why this chapter:** you said the goal is to *explain* observability to others with confidence. Here
are ready explanations that build up step by step (like virtualization → containers), and an A–Z glossary.

---

## 1. The 2-minute explanation

> Modern applications are many small services talking over a network. When something goes wrong, you
> can't stop the system to debug it, so each part has to **report about itself**. That reported data is
> called **telemetry**, and **observability** is how well we can understand the system from it —
> including problems nobody predicted.
>
> There are three main kinds of telemetry. **Metrics** are numbers over time, like requests per second,
> error rate and memory; they tell us *that* something is wrong and *when*. **Logs** are the detailed
> event records each service writes; they tell us *why*. **Traces** follow one request through all the
> services and show *where* the time went or the error happened.
>
> We collect them with tools like **Prometheus and Grafana** for metrics, **Fluent Bit, Elasticsearch
> and Kibana** for logs, and **OpenTelemetry with Jaeger** for traces. With dashboards and alerts we
> notice problems early, and with the three signals linked by a trace ID we find the root cause in minutes.

## 2. The 10-minute explanation (build it up in this order)

1. **The system**: clients send requests, servers send responses with status codes. Microservices =
   one click becomes many internal requests. (Day 1)
2. **Resources**: every service uses CPU, memory, disk, network; limits cause throttling or OOMKills. (Day 2)
3. **The problem**: in a distributed system you can't attach a debugger; you rely on what parts report.
   Monitoring = known problems; observability = any question. (Day 3)
4. **Metrics**: time series with labels; counters, gauges, histograms; rate; percentiles over averages;
   RED for services, USE for resources. (Days 4–6)
5. **Logs**: structured events with levels; shipped, parsed, enriched, indexed, searched. (Days 7–8)
6. **Traces**: spans with parent/child, trace ID passed in the `traceparent` header; OpenTelemetry. (Days 9–10)
7. **Together**: metrics → when, traces → where, logs → why; linked by labels, time and trace_id. (Day 11)
8. **Using it**: dashboards (read for changes from baseline), alerts on symptoms, SLOs and error
   budgets. (Days 12–13)
9. **Incidents**: detect, triage, mitigate, resolve, learn; RCA with 5 whys, blameless. (Day 14)
10. **Show it**: draw MiniShop's three pipelines and walk one failed checkout through them.

## 3. Questions people will ask you (practise the answers)

- What's the difference between monitoring and observability?
- Why are averages misleading for latency? What is p99?
- Why shouldn't a user ID be a Prometheus label?
- What is a span? How does a trace cross service boundaries?
- How would you find why checkout got slow yesterday at 14:00?
- What is an SLO, and what is an error budget?
- What makes an alert good? What is alert fatigue?
- Pull vs push for telemetry — examples of each?
- Walk me through a log line's journey into Kibana.

---

## 4. Glossary A–Z

| Term | Meaning |
|---|---|
| **Agent** | small program next to an app that collects/sends telemetry (Fluent Bit, OTel agent) |
| **Aggregation** | combining many values: sum, avg, max, count, group by |
| **Alert** | a notification fired when a rule's condition holds long enough |
| **Alertmanager** | routes, groups and silences Prometheus alerts |
| **Apdex** | user-satisfaction score from latency |
| **APM** | Application Performance Monitoring (request performance + traces) |
| **Attribute** | key=value detail on a span (`http.method=POST`) |
| **Availability** | % of time/requests the service works ("nines") |
| **Backend** | where telemetry is stored and queried |
| **Backpressure** | a slow downstream step telling upstream to slow down (e.g. HTTP 429) |
| **Baseline** | the normal level of a metric |
| **Bucket** | a range in a histogram (<100 ms, <250 ms…) |
| **Burn rate** | how fast the error budget is being used |
| **Cardinality** | number of distinct time series (keep labels small) |
| **Collector** | receives, processes and forwards telemetry (OTel Collector, Logstash) |
| **Context propagation** | passing trace ID/span ID between services (traceparent header) |
| **Correlation ID** | an ID passed through all services to link their logs (request ID) |
| **Counter** | metric that only increases; use rate() |
| **Dashboard** | page of panels about one topic |
| **Distributed system** | an application made of many parts on a network |
| **Enrichment** | adding context (pod, namespace) to telemetry |
| **Error budget** | allowed failures = 100% − SLO |
| **Error rate** | failed ÷ total requests |
| **Exemplar** | a metric sample that points to an example trace |
| **Exporter** | helper exposing metrics of something you can't change (node-exporter); in OTel: sends data to a backend |
| **Gauge** | metric that goes up and down |
| **Golden signals** | latency, traffic, errors, saturation |
| **Histogram** | metric counting values into buckets; enables percentiles |
| **Incident** | unplanned event harming the service |
| **Index** | structure that makes searching fast (inverted index for logs) |
| **Instrumentation** | making code produce telemetry (auto or manual) |
| **KQL** | Kibana Query Language |
| **Label** | key=value on a metric identifying *which* thing (service, pod) |
| **Latency** | time a request takes |
| **Log** | record of one event, with time, level, message, fields |
| **Log level** | TRACE, DEBUG, INFO, WARN, ERROR, FATAL |
| **Mapping** | field types in Elasticsearch |
| **Metric** | a number measured repeatedly over time |
| **Mitigation** | stopping user pain quickly (rollback, scale) before the real fix |
| **MTTD / MTTR** | mean time to detect / to recover |
| **OOMKilled** | container killed for exceeding its memory limit |
| **OpenTelemetry (OTel)** | vendor-neutral standard for producing and sending telemetry |
| **OTLP** | OpenTelemetry Protocol (ports 4317/4318) |
| **Panel** | one graph/number on a dashboard |
| **Percentile** | p95 = 95% of values are below this |
| **Postmortem** | written review of an incident (blameless) |
| **PromQL** | Prometheus query language |
| **Pull / push** | backend fetches data / app sends data |
| **Rate** | per-second increase of a counter |
| **RCA** | root cause analysis |
| **RED** | Rate, Errors, Duration — for services |
| **Retention** | how long data is kept |
| **Runbook** | how-to document for an alert |
| **Sample** | one (timestamp, value) measurement |
| **Sampling** | keeping only some traces (head or tail) |
| **Saturation** | work waiting because a resource is full |
| **Scrape** | Prometheus fetching a /metrics page |
| **Service discovery** | automatically finding what to monitor |
| **ServiceMonitor** | Kubernetes object telling Prometheus what to scrape |
| **SLA / SLO / SLI** | promise to customers / internal target / the measurement |
| **Span** | one step of a trace, with start time and duration |
| **Structured log** | log as named fields (JSON) |
| **Telemetry** | data a system emits about itself |
| **Threshold** | value at which an alert or colour changes |
| **Throttling** | container slowed down at its CPU limit |
| **Throughput** | requests per second |
| **Time series** | the sequence of samples of one metric+labels |
| **Trace** | the full journey of one request through the system |
| **Trace ID** | the ID shared by all spans of one trace (also written in logs) |
| **traceparent** | the W3C header carrying trace context |
| **TSDB** | time series database |
| **USE** | Utilisation, Saturation, Errors — for resources |
| **Utilisation** | % of a resource in use |
| **Waterfall** | trace view of spans as bars on a timeline |
| **Working set** | memory a container really needs; compared to its limit |
