# Day 4 — Metrics I: what a metric is

**Why this chapter:** metrics are the signal you will look at most (every graph on every dashboard).
Today: what a metric is made of, the four types, and why averages can lie.

---

## 1. A metric is a number measured again and again

A **metric** is one thing you measure, as a number, at regular moments. Each measurement is a
**sample** = (timestamp, value). The list of samples over time is a **time series**.

```
metric: memory used by cart-service (MiB)

time   10:00  10:00:30  10:01  10:01:30  10:02
value   42      43       43      45       44        ← each pair is a sample
```

Drawn as a line, that is the graph you see in Grafana.

## 2. Labels (dimensions)

One metric name usually has **labels**: key=value pairs saying *which* thing was measured.

```
http_requests_total{service="cart-service",  method="GET",  status="200"}  10234
http_requests_total{service="cart-service",  method="POST", status="500"}     12
http_requests_total{service="order-service", method="POST", status="201"}   1890
```

- Each **unique combination of labels is its own time series**.
- Labels let you **slice**: requests *per service*, errors *per status code*, memory *per pod*.
- **Cardinality** = how many different time series a metric produces. Labels with endless values
  (user ID, request ID, email) create millions of series and can crash the metrics system. Rule:
  **labels must have a small set of values** (service, method, status — yes; user ID — no; put those in logs).

## 3. The four metric types

| Type | Behaviour | Example | Hospital |
|---|---|---|---|
| **Counter** | only goes up (resets to 0 when the program restarts) | total requests served, total errors | patients treated since opening |
| **Gauge** | goes up and down | memory in use, queue length, temperature | patients in the ward right now |
| **Histogram** | counts values into **buckets** | how many requests took <100 ms, <250 ms, <500 ms, <1 s… | waiting times grouped by range |
| **Summary** | the app pre-computes percentiles itself | p50, p95, p99 latency | (less used today) |

### Why a counter's raw value is useless, and what `rate` means

"Total requests = 1 048 220" tells you nothing about *now*. What you want is **how fast it grows**:

```
10:00  total = 1000
10:01  total = 1600      → 600 more in 60 s → rate = 10 requests per second
```

That calculation is called **rate** (per second) or **increase** (over a period). Requests per second,
errors per second — all come from counters + rate.

## 4. Aggregation: combining many series

| Operation | Example question |
|---|---|
| **sum** | total requests per second across all pods |
| **avg** (average) | average memory of the 3 replicas |
| **max / min** | the busiest pod |
| **count** | how many pods are up |
| **group by** | sum *per service*, max *per node* |

## 5. Averages lie: percentiles

Ten requests took these times (ms): 50, 52, 55, 50, 51, 53, 54, 50, 52, **3000**.

- **Average** = 552 ms → "everything is a bit slow". Wrong: 9 users were fast, 1 waited 3 seconds.
- **Percentiles** describe the spread:

| Percentile | Meaning | Here |
|---|---|---|
| **p50** (median) | half the requests were faster than this | ~52 ms |
| **p95** | 95% were faster; the slowest 5% were slower | ~3000 ms |
| **p99** | 99% were faster | ~3000 ms |

We watch **p95 / p99 latency** because they show the **users having a bad time**. If you have 1 million
requests a day, p99 = 10 000 unhappy requests. Histograms are what make percentiles possible.

## 6. Resolution and retention

- **Scrape / sample interval**: how often a value is taken (we use every 30 s). Shorter = more detail, more storage.
- **Retention**: how long samples are kept (we keep 2 days in the lab; companies keep weeks to a year).
- **Downsampling**: keeping old data at lower detail (e.g. one value per hour) to save space.

---

## Say it in your own words

1. What is a sample, and what is a time series?
2. Why should "user ID" never be a metric label? Where should it go instead?
3. Counter vs gauge: give two examples of each from MiniShop.
4. Why do we look at p95 latency instead of the average?
5. A counter shows 5000 now and 5600 one minute later. What is the rate?

## Words you learned

metric, sample, timestamp, time series, label, dimension, cardinality, counter, gauge, histogram,
bucket, summary, rate, increase, aggregation, sum/avg/max/count, group by, average, percentile,
p50/median, p95, p99, scrape interval, retention, downsampling
