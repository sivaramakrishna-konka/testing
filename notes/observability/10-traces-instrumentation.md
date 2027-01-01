# Day 10 — Traces II: instrumentation and OpenTelemetry

**Why this chapter:** spans don't appear by magic; something in the code must create them. Today: how
apps are instrumented, and OpenTelemetry, the standard everyone uses now.

---

## 1. Instrumentation, again

**Instrumentation** = making a program produce telemetry. Two ways:

| | **Automatic** (auto-instrumentation) | **Manual** |
|---|---|---|
| How | an **agent** hooks into the program and the libraries it uses | you write code: "start span… end span" |
| Effort | almost none | some code in each service |
| Covers | standard things: incoming HTTP, outgoing HTTP, database calls, queues | anything, including your business steps ("validate cart", "apply discount") |
| Typical | Java, Node.js, Python, .NET | Go, Rust, C++ (no runtime to hook into), or extra detail anywhere |

In practice you combine them: auto for the basics, manual for important business steps.

## 2. How an agent can trace without code changes

| Language | How the agent gets in | MiniShop |
|---|---|---|
| Java | `-javaagent:` flag: rewrites classes as the JVM loads them | gateway, user, order |
| Node.js | `--require` loads it first; it wraps modules (http, express, mongodb) | product-service |
| Python | `opentelemetry-instrument` wrapper replaces libraries at import | payment, notification-worker |
| Go | **no agent possible**: one compiled binary, nothing to hook at runtime → code (`tracing.go`) | cart-service |

## 3. OpenTelemetry (OTel)

Before OTel, every vendor had its own agents and formats: switching tools meant re-instrumenting
everything. **OpenTelemetry** is the **open, vendor-neutral standard** for producing and sending
telemetry (traces, metrics and logs). Instrument once, send anywhere.

| OTel part | What it is |
|---|---|
| **API** | the functions your code calls ("start a span") |
| **SDK** | the implementation: batching, sampling, exporting |
| **Instrumentation libraries / agents** | ready-made auto-instrumentation for popular libraries |
| **OTLP** | OpenTelemetry Protocol: the format telemetry is sent in (port 4317 gRPC, 4318 HTTP) |
| **Collector** | a separate program that receives telemetry, processes it, and exports it to backends |
| **Semantic conventions** | standard attribute names: `http.method`, `db.system`, `service.name` — so every tool understands them |

### The OTel Collector

```
apps ──OTLP──► [ receivers ] → [ processors ] → [ exporters ] ──► Jaeger / Tempo / vendor
                (accept data)   (batch, sample,   (send to one
                                 add/remove        or more
                                 attributes)       backends)
```

Why put a Collector in the middle: apps know **one address**; you can change or add backends without
touching apps; batching, retries and sampling happen in one place.

## 4. Configuration is by environment variables

OTel SDKs and agents read standard variables, so every language is configured the same way:

| Variable | Meaning | MiniShop value |
|---|---|---|
| `OTEL_SERVICE_NAME` | the name shown in the UI | `order-service` |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | where to send | `http://otel-collector.tracing:4318` |
| `OTEL_TRACES_EXPORTER` | `otlp` or `none` | `otlp` |
| `OTEL_SDK_DISABLED` | switch everything off | `true` until the collector exists |
| `OTEL_RESOURCE_ATTRIBUTES` | extra labels for all telemetry | `deployment.environment=kind` |

## 5. Trace backends

| Tool | Notes |
|---|---|
| **Jaeger** | open source (CNCF), own UI: search traces by service, operation, duration, tags; service map. MiniShop uses it. |
| **Grafana Tempo** | cheap storage, viewed in Grafana |
| **Zipkin** | the older open-source tracer |
| Commercial | Datadog APM, New Relic, Dynatrace, Elastic APM, Azure Application Insights … all accept OTLP |

## 6. MiniShop's tracing, end to end (after "day 6")

```
gateway, user, order (Java agent) ┐
product (Node auto)               ├─ OTLP ─► OTel Collector ─► Jaeger ─► Elasticsearch (storage)
payment, notification (Python)    │                              │
cart (Go, manual code)            ┘                              └─► Jaeger UI http://docker.konka.tech:16686
```

---

## Say it in your own words

1. Automatic vs manual instrumentation: when do you need manual?
2. Why can't Go use an agent the way Java does?
3. What problem did OpenTelemetry solve?
4. Name the three stages inside an OTel Collector.
5. What does `OTEL_SERVICE_NAME` do, and why is configuration by environment variables useful?

## Words you learned

automatic instrumentation, manual instrumentation, agent, javaagent, OpenTelemetry, OTel API, SDK,
OTLP, Collector, receiver, processor, exporter, semantic conventions, OTEL_* variables, Jaeger, Tempo,
Zipkin, APM
