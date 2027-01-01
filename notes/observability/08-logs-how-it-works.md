# Day 8 — Logs II: how a logging system works

**Why this chapter:** with 20 pods on 3 machines, you can't run `kubectl logs` on each one. Logs are
brought to one central place. Today: every step of that journey, and the words for each.

---

## 1. Why centralise logs

- Pods die and their local logs disappear with them.
- One problem spans many services and machines.
- You need **search** ("all errors of order-service in the last hour") and **charts** ("errors per service").

So: **collect** logs from everywhere → **process** them → **store** them in one searchable place → **show** them.

## 2. The pipeline, step by step

```
 app writes      runtime saves   agent reads    processor        storage           UI
 to stdout   →   a file on   →   and ships  →   parses,      →   indexes and   →   search,
                 the node        it             enriches         keeps it          charts
```

| Step | Word | What happens | MiniShop |
|---|---|---|---|
| 1 | **emit** | the app prints a line | cart-service prints JSON |
| 2 | **capture** | the container runtime writes stdout to `/var/log/containers/…log` | containerd |
| 3 | **collect / ship** | an **agent** on every node reads new lines (like `tail -f`) and sends them | Fluent Bit (DaemonSet) |
| 4 | **enrich** | add context: which namespace, pod, container, node | Fluent Bit's kubernetes filter |
| 5 | **parse** | turn text into fields; parse JSON; unify field names | Logstash filter |
| 6 | **buffer** | hold logs in a queue if the next step is slow or down | Fluent Bit memory buffer, Logstash queue |
| 7 | **index & store** | save, make every field searchable | Elasticsearch |
| 8 | **search & visualise** | queries, tables, charts, dashboards | Kibana |

## 3. Key ideas inside the pipeline

### Parsing
Turning `"method=GET path=/api/cart status=500 ms=12"` into fields `method`, `path`, `status`, `ms`.
JSON logs need almost no parsing; plain text needs patterns (in Logstash: `grok`, `kv`, `json` filters).

### Enrichment
Adding information the app didn't write: Kubernetes namespace/pod/container, node name, environment,
geo location from an IP… This is how you can filter "all logs from namespace minishop".

### Buffering and backpressure
If storage is slow, the shipper must not lose logs. It keeps them in a **buffer** (memory or disk) and
**retries**. If the buffer is full, it must slow down or drop. **Backpressure** = a downstream step
telling upstream "slow down, I'm full" (that's the HTTP **429** we saw from Logstash to Fluent Bit).

### Indexing
To search millions of lines in milliseconds, the store builds an **index** — like the index at the back
of a book: for each word, the list of lines that contain it (**inverted index**). Indexing makes search
fast, but costs disk and CPU.

### Mapping (schema)
The store decides each field's **type**: text (searchable words), keyword (exact value), number, date.
If two services send the same field name with different types (`status` as a number and as text), you
get a **mapping conflict** and lines are rejected. (That's why our Logstash puts app fields under a
"flattened" `app` field.)

### Retention and lifecycle
Logs are big. You keep them for a **retention** period (7, 30, 90 days), then delete or archive them.
Often in tiers: **hot** (fast disks, recent days) → **warm/cold** (cheaper) → delete.

## 4. Searching logs

- **Full-text search**: find words anywhere: `"payment failed"`.
- **Field search**: `service:order-service and level:error`.
- **Ranges and time**: `ms > 1000`, last 15 minutes.
- **Aggregations**: count errors per service, top 10 messages → turn logs into charts.
- **Log-based metrics**: count matching log lines over time (useful when an app has no metrics).

Kibana uses **KQL** (Kibana Query Language) for this.

## 5. Common stack names

| Name | Means |
|---|---|
| **ELK** | **E**lasticsearch + **L**ogstash + **K**ibana |
| **EFK** | Elasticsearch + **F**luentd/Fluent Bit + Kibana |
| **Elastic Stack** | ELK + Beats (small shippers like Filebeat) |
| **Loki + Grafana** | a cheaper design: indexes only labels, not every word |

MiniShop uses **Fluent Bit → Logstash → Elasticsearch → Kibana** (EFK + Logstash = both!).

## 6. How logging pipelines break (and how you notice)

| Break | Symptom |
|---|---|
| app doesn't log / wrong level | nothing to find |
| agent can't read files | no new logs from one node |
| processor can't write to storage (permission, mapping) | processor queue full → agent gets 429 / retries |
| storage disk full | storage stops accepting writes (read-only) |
| wrong time range / index in the UI | "no results" although logs exist |

Read pipelines **from the start**: if the first step complains, the cause is often **further down**.

---

## Say it in your own words

1. Name the 8 steps from "app prints a line" to "I see it in Kibana".
2. What is enrichment? Give two fields our pipeline adds.
3. What is backpressure? Where did we see it in MiniShop?
4. What is an inverted index, in one sentence?
5. What is a mapping conflict and how does our setup avoid it?
6. What do ELK and EFK stand for?

## Words you learned

centralised logging, emit, capture, collect, ship, agent, DaemonSet, enrich, parse, grok, buffer,
retry, backpressure, index, inverted index, mapping, field type, mapping conflict, retention, hot/warm/cold,
full-text search, field search, aggregation, log-based metric, KQL, ELK, EFK, Elastic Stack, Loki
