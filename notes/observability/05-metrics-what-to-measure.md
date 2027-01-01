# Day 5 — Metrics II: what to measure

**Why this chapter:** you could measure thousands of things. This chapter gives you the methods
experts use to choose, and a long list of real metrics with what each one tells you.

---

## 1. The key service numbers, explained

| Metric | Meaning | How it's calculated | Healthy looks like |
|---|---|---|---|
| **Requests per second (RPS, throughput)** | how much traffic | rate of a request counter | follows normal daily pattern |
| **Error rate (%)** | share of requests that fail | errors ÷ all requests × 100 | close to 0%; spikes = trouble |
| **Errors per second** | absolute number of failures | rate of an error counter | — (always read together with RPS) |
| **Latency p50 / p95 / p99** | how long requests take | from a histogram | p95 stable and low |
| **Availability / uptime (%)** | share of time (or requests) the service worked | good ÷ total | 99.9% or better |
| **Saturation** | how close to "full" | queue length, CPU throttling, % of limit | well below the limit |

### Availability and "nines"

| Availability | Downtime allowed per month (~30 days) |
|---|---|
| 99% ("two nines") | ~7 h 12 min |
| 99.9% ("three nines") | ~43 min |
| 99.99% ("four nines") | ~4 min 19 s |
| 99.999% ("five nines") | ~26 s |

Each extra nine is ~10× harder and more expensive.

## 2. Three methods for choosing what to watch

### RED — for every service (things that handle requests)
- **R**ate — requests per second
- **E**rrors — failed requests per second (or %)
- **D**uration — latency (p95/p99)

If you only build one dashboard per service, build RED.

### USE — for every resource (CPU, memory, disk, network, queues)
- **U**tilisation — % busy
- **S**aturation — work waiting
- **E**rrors — resource errors

### The four golden signals (Google SRE book) — for anything users touch
- **Latency**, **Traffic**, **Errors**, **Saturation**

They overlap on purpose: RED ≈ golden signals for services, USE for machines. Learn RED and USE by heart.

## 3. A long list of real metrics (and what each tells you)

### Application / service
| Metric | Tells you |
|---|---|
| requests per second, per endpoint | which features are used, traffic spikes |
| error rate per endpoint and status code | what is failing, 4xx (client) vs 5xx (us) |
| p95 / p99 latency per endpoint | which feature is slow |
| in-flight (concurrent) requests | how busy the service is right now |
| request / response size | unusually big payloads |
| business metrics: orders per minute, payment success %, sign-ups | is the *business* working (often the best alert!) |
| Apdex score | user satisfaction from latency (satisfied / tolerating / frustrated) |

### Runtime (inside the program)
| Metric | Tells you |
|---|---|
| JVM heap used, garbage collection (GC) pauses | Java memory pressure; long GC = slow requests |
| threads, thread pool usage | running out of workers |
| open file descriptors | leaks, "too many open files" |
| event loop lag (Node.js) | the single thread is blocked |
| goroutines (Go) | leaks in Go programs |

### Dependencies
| Metric | Tells you |
|---|---|
| database query duration, queries per second | slow queries, load on the DB |
| connection pool used / max | waiting for a DB connection |
| cache hit ratio (Redis) | cache working? low ratio = more DB load |
| queue depth / consumer lag (RabbitMQ, Kafka) | messages piling up, consumers too slow |
| calls to external APIs: rate, errors, latency | the bank / partner API is the problem |

### Container / Kubernetes
| Metric | Tells you |
|---|---|
| container CPU usage vs limit, CPU throttling | needs more CPU |
| container memory working set vs limit | close to OOMKilled |
| pod restarts | crashes |
| pod phase (Running, Pending, Failed) | can't schedule, crashing |
| deployment replicas available vs desired | missing replicas |
| OOMKilled count | memory limit too low or leak |

### Machine (node / host)
| Metric | Tells you |
|---|---|
| CPU %, load average | machine busy |
| memory available | machine close to full |
| disk used %, disk I/O, I/O wait | disk full or too slow |
| network bytes in/out, errors, dropped packets | network trouble |

## 4. Good metrics vs vanity metrics

- **Good**: you would **act** on it (page someone, scale up, roll back).
- **Vanity**: looks nice but changes nothing ("total requests since 2019").
- Prefer **symptoms users feel** (errors, latency) over **causes** (CPU 80%) for alerts; use causes to investigate.

---

## Say it in your own words

1. What does RED stand for? Draw the three panels for cart-service.
2. What does USE stand for, and which one of its letters is the strongest warning?
3. 99.9% availability: how much downtime per month is that?
4. Why is "orders per minute" sometimes a better alert than "CPU %"?
5. Name three dependency metrics and what each one warns about.

## Words you learned

throughput, RPS, error rate, latency percentiles, availability, uptime, nines, RED, USE, four golden
signals, in-flight requests, Apdex, business metric, GC pause, thread pool, file descriptor, event loop
lag, connection pool, cache hit ratio, queue depth, consumer lag, load average, I/O wait, vanity metric
