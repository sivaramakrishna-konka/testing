# Observability from A to Z

A reading guide for someone who knows **nothing** about observability yet.
Every word is explained before it is used, the same way you explain virtualization before containers.
Read one chapter a day (15–20 minutes). Each chapter ends with **"Say it in your own words"**: answer
those out loud. If you can explain it, you know it.

One example runs through the whole guide: **MiniShop**, our online shop
(frontend → gateway → user / product / cart / order / payment services → databases).
And one picture to keep in mind: **a hospital patient**.

| Hospital | Observability |
|---|---|
| Vital signs on a screen: heart rate, temperature, blood pressure, every few seconds | **Metrics** |
| The doctor's and nurses' written notes: "10:42 patient complained of chest pain" | **Logs** |
| The patient's path through the hospital: reception → X-ray → doctor → pharmacy, with times | **Traces** |
| The doctor working out *why* the patient is ill | **Troubleshooting / RCA** |

## Chapters

| Day | Chapter | You learn |
|---|---|---|
| 1 | [Systems, requests and why things break](01-systems-and-requests.md) | server, client, request, response, latency, throughput, errors, status codes, microservices |
| 2 | [Computer resources](02-computer-resources.md) | CPU, memory, disk, network, process, container, limits, utilisation, saturation |
| 3 | [Monitoring vs observability](03-monitoring-vs-observability.md) | telemetry, signals, instrumentation, the three pillars, agent, collector, backend |
| 4 | [Metrics I: what a metric is](04-metrics-basics.md) | time series, sample, labels, counter, gauge, histogram, rate, average vs percentile |
| 5 | [Metrics II: what to measure](05-metrics-what-to-measure.md) | requests per second, error rate, latency, availability, RED, USE, golden signals, a long list of real metrics |
| 6 | [Metrics III: how a metrics system works](06-metrics-how-it-works.md) | exposition, scraping, pull vs push, exporters, time series database, queries, retention |
| 7 | [Logs I: what a log is](07-logs-basics.md) | log line anatomy, log levels, structured vs unstructured, stdout, request IDs |
| 8 | [Logs II: how a logging system works](08-logs-how-it-works.md) | collect, parse, enrich, buffer, index, store, search, retention, ELK |
| 9 | [Traces I: what a trace is](09-traces-basics.md) | trace, span, parent/child, trace ID, context propagation, sampling |
| 10 | [Traces II: instrumentation and OpenTelemetry](10-traces-instrumentation.md) | auto vs manual instrumentation, agent, SDK, OTel, Collector, OTLP, Jaeger |
| 11 | [Connecting the three signals](11-connecting-signals.md) | correlation, trace_id in logs, metric → trace → log workflow |
| 12 | [Dashboards: reading and building](12-dashboards.md) | panels, graph reading, baselines, spikes, what a good dashboard shows |
| 13 | [Alerting, SLI, SLO, SLA](13-alerting-and-slos.md) | thresholds, symptoms vs causes, alert fatigue, runbooks, error budget |
| 14 | [Incidents, troubleshooting, RCA](14-incidents-and-rca.md) | incident lifecycle, MTTD, MTTR, the debugging method, 5 whys, blameless postmortem |
| 15 | [The tools landscape](15-tools-landscape.md) | Prometheus, Grafana, ELK, Loki, Jaeger, OTel, commercial tools, what MiniShop uses |
| 16 | [Explaining it to others + glossary](16-explain-it-and-glossary.md) | a 2-minute and a 10-minute explanation, A–Z glossary |

After this guide, the hands-on part (commands, PromQL, Kibana, drills on our cluster) is in
`minishop/k8s/observability/learning/README.md`.
