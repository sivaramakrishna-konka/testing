# Day 11 — Connecting the three signals

**Why this chapter:** each signal alone tells part of the story. The real power is moving from one to
the next in seconds. Today: how they are linked, and the standard investigation flow.

---

## 1. Each signal's strength and weakness

| Signal | Strength | Weakness |
|---|---|---|
| Metrics | cheap, always on, great for "is it wrong / since when / how much" | no details about individual requests |
| Logs | full detail of each event | huge volume, hard to see the big picture |
| Traces | show the path and where time went | sampled, need instrumentation everywhere |

## 2. The standard investigation flow

```
   ALERT / USER COMPLAINT
            │
            ▼
   METRICS  ── what is wrong, how bad, since when, which service?
            │  (dashboard: error rate of order-service up since 14:05)
            ▼
   TRACES   ── where in the request path?
            │  (slow/failed traces of order-service: the time is in payment-service)
            ▼
   LOGS     ── why?
            │  (payment-service logs with that trace_id: "bank API timeout after 5s")
            ▼
   CAUSE → FIX → confirm on the same metric graph
```

Short version to remember: **metrics → when; traces → where; logs → why.**

## 3. What links them

| Link | How it works | MiniShop |
|---|---|---|
| **Same labels everywhere** | `service`, `namespace`, `pod` mean the same in metrics, logs and traces | `service="cart-service"` in Prometheus and Kibana |
| **Time** | line up the same minute in every tool | Grafana and Kibana on the same time range |
| **trace_id in logs** | every log line written during a request carries the trace ID | Logstash copies `trace_id` into its own field |
| **Exemplars** | a metric sample remembers one example trace ID ("this slow bucket: trace 4bf9…") | possible later in Grafana |
| **Request ID** | the older, simpler version of trace_id | gateway's `X-Request-Id` |

## 4. A worked example

User: "I can't add items to my cart."

1. **Metrics** (Grafana): cart-service error rate 40% since 09:12. Memory, CPU normal. Redis pod restarted at 09:12.
2. **Logs** (Kibana): `service:"cart-service" and level:"error"` → `"redis error: connection refused"` from 09:12.
3. **Metrics again**: Redis memory hit its limit at 09:11 → **OOMKilled**.
4. **Cause**: Redis needs more memory (or carts aren't expiring). **Fix**: raise the limit / check the expiry.
5. **Confirm**: cart-service error rate back to 0% on the same graph.

Notice: the symptom was in cart-service, the **cause** in Redis (a dependency). Linked signals took you there.

---

## Say it in your own words

1. In one sentence each: what does each signal answer in an investigation?
2. Why is it important that all three use the same `service` name?
3. How does `trace_id` in log lines save time?
4. In the example, why wasn't cart-service itself the root cause?

## Words you learned

correlation, investigation flow, consistent labels, trace_id in logs, exemplar, request ID, symptom vs cause
