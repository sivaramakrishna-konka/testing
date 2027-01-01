# Day 9 — Traces I: what a trace is

**Why this chapter:** in a microservice system, "checkout is slow" could be any of 6 services. A trace
shows the full path of one request and how long each step took. Today: trace, span, and how services
pass the trace along.

---

## 1. The problem traces solve

Metrics: "checkout p95 = 2 s". Logs: lines in 6 services. Neither shows **how one request moved**
through all of them and **where the 2 s went**. In the hospital: you know the patient waited 4 hours,
but not *which department* kept them waiting.

## 2. Trace and span

- A **trace** = the complete journey of **one request** through the system.
- A **span** = **one step** in that journey: one service handling it, one database query, one call to
  another service. Each span has a **start time** and a **duration**.
- Spans are nested: a span that causes another is its **parent**; the caused one is a **child**. The
  first span (no parent) is the **root span**.

```
Trace 4bf92f35…  "POST /api/orders"  total 2000 ms

gateway       POST /api/orders           |██████████████████████████████████████| 2000 ms  (root)
 order-service  POST /api/orders          |█████████████████████████████████████ | 1950 ms
  cart-service    GET /api/cart            |█|                                       20 ms
   redis           HGETALL                  ||                                        2 ms
  product-service GET /api/products/5       |█|                                      30 ms
  payment-service POST /internal/charge        |███████████████████████████████|   1800 ms  ← here
  postgres        INSERT orders                                                |█|  15 ms
```

This picture is the **waterfall view** (or Gantt view). Read it top-down: the long bar with no long
children is where the time is really spent.

## 3. What a span contains

| Part | Example |
|---|---|
| **name** (operation) | `POST /internal/payments/charge` |
| **trace ID** | `4bf92f3577b34da6a3ce929d0e0e4736` — the same for every span of this trace |
| **span ID** | `00f067aa0ba902b7` — unique for this span |
| **parent span ID** | the span that called it |
| **start time, duration** | 10:42:05.120, 1800 ms |
| **attributes** (tags) | `http.method=POST`, `http.status_code=200`, `app.user_id=7`, `db.system=redis` |
| **status** | OK or ERROR |
| **events** | timestamped notes inside the span: "retry 1", an exception with its message |
| **service name** | `payment-service` |

## 4. Context propagation: how the trace crosses services

Service A calls service B over HTTP. How does B know it is part of A's trace?
A **puts the trace ID and its span ID in a request header**; B reads it and creates a child span.

The standard header (W3C Trace Context) is **`traceparent`**:

```
traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01
             │  └──────── trace ID ──────────────┘ └ parent span ┘ └ flags (01 = sampled)
             version
```

Passing this context along is called **context propagation**. If one service in the chain doesn't pass
it, the trace **breaks** into two separate traces. For message queues (RabbitMQ, Kafka) the context
travels in the **message headers** instead.

## 5. Sampling: you can't keep every trace

A busy system produces millions of traces. **Sampling** = deciding which ones to keep.

| Type | How | Pro / con |
|---|---|---|
| **Head sampling** | decide at the start (e.g. keep 10% at random) | cheap, but may miss the rare slow/failed request |
| **Tail sampling** | decide at the end, after seeing the whole trace (keep all errors and slow ones + a few normal) | keeps the interesting ones, needs a collector to hold traces briefly |

The sampled flag (`-01` at the end of `traceparent`) tells the next services "this one is being kept".

## 6. What traces are great at

- Finding **which service** makes a request slow or fail.
- Seeing **calls you didn't know about** (e.g. one request calling the DB 50 times — the "N+1" problem).
- Building a **service map**: a diagram of who calls whom, drawn automatically from traces.
- Explaining **cascading failures**: the error started in the deepest span and bubbled up.

---

## Say it in your own words

1. What is the difference between a trace and a span?
2. In the waterfall above, which service would you investigate, and why?
3. What is the `traceparent` header for? What happens if a service doesn't forward it?
4. Head vs tail sampling: which one keeps all failed requests?
5. How does a trace cross from order-service to notification-worker through RabbitMQ?

## Words you learned

trace, span, root span, parent, child, waterfall view, trace ID, span ID, attribute, tag, span status,
span event, context, context propagation, W3C Trace Context, traceparent, sampling, head sampling,
tail sampling, service map, N+1 problem
