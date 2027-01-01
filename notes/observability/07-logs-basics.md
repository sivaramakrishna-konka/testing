# Day 7 — Logs I: what a log is

**Why this chapter:** metrics tell you *that* something is wrong. Logs tell you *what exactly happened*.
Today: what a log line contains, log levels, and why structured logs matter.

---

## 1. A log is a diary entry written by a program

A **log** (log line, log entry, log event) is a record of **one thing that happened**, written by the
program at that moment.

```
2026-12-26T10:42:07.120Z ERROR order-service  payment failed: card declined  orderId=42 userId=7
```

### Anatomy of a log line

| Part | Example | Why it matters |
|---|---|---|
| **timestamp** | 2026-12-26T10:42:07.120Z | *when* (always in UTC; the `Z` means UTC) |
| **level** | ERROR | how serious |
| **source** | order-service | *who* wrote it |
| **message** | payment failed: card declined | *what* happened, in words |
| **context fields** | orderId=42 userId=7 | the details to find and group events |

Metrics vs logs: a metric says "**12 errors** in the last minute"; logs give you **each of the 12** with its details.

## 2. Log levels

| Level | Use it for | MiniShop example |
|---|---|---|
| **TRACE** | extremely detailed steps (almost never on in production) | "entering function calcTotal" |
| **DEBUG** | details for developers while debugging | "cart has 3 items: [...]" |
| **INFO** | normal important events | "order 42 placed", "server started on port 8082" |
| **WARN** | something unexpected, but the program coped | "retrying payment call (1/3)" |
| **ERROR** | an operation failed | "payment failed: timeout" |
| **FATAL** / CRITICAL | the program cannot continue and stops | "cannot connect to database, exiting" |

Production usually runs at **INFO**: INFO, WARN, ERROR and FATAL are written; DEBUG/TRACE are not
(they are too many and slow things down). You can raise the level temporarily to investigate.

## 3. Unstructured vs structured logs

**Unstructured** (plain text) — easy for humans, hard for machines:
```
Order 42 failed for user 7 because card was declined after 1834ms
```
To find "all failures slower than 1 s" you'd need fragile text patterns.

**Structured** (usually **JSON**) — every detail is a named field:
```json
{"time":"2026-12-26T10:42:07Z","level":"error","service":"order-service",
 "msg":"payment failed","reason":"card_declined","orderId":42,"userId":7,"ms":1834}
```
Now a log system can answer: `level:error and reason:card_declined and ms > 1000` instantly.

**Always prefer structured logs.** In MiniShop, the Go, Node and Python services log JSON; the Java
services are still plain text (to be switched).

## 4. Where logs go: stdout and stderr

- Every program has two output streams: **stdout** (normal output) and **stderr** (error output).
- **In containers, the rule is: log to stdout/stderr, not to files.** The container runtime captures
  the streams and writes them to a file on the node; `kubectl logs` reads that file; log agents ship it.
- Log files that grow forever fill the disk, so they are **rotated**: renamed and replaced when they
  reach a size, old ones deleted.

## 5. Correlation: request IDs and trace IDs

One request produces log lines in several services. To find all of them:

- The first service (our gateway) creates a unique **request ID** (correlation ID) and passes it on in a header.
- Every service writes that ID in its log lines.
- Search for the ID → you see the whole story across services.

With tracing (Day 9), the **trace ID** plays the same role and also links logs to traces.

## 6. What to log — and what never to log

Log: important business events, errors with their cause, warnings, start/stop, slow operations, decisions.

**Never log**: passwords, full card numbers, CVV, tokens/secrets, full personal data. (MiniShop logs only
the card brand + last 4 digits.) Logs are read by many people and kept for a long time.

Don't log too much either: logging every successful health check, every loop iteration, costs money
and hides the important lines ("noise").

---

## Say it in your own words

1. What are the five parts of a log line?
2. Which log level for: "retrying a call", "order placed", "cannot start, DB unreachable"?
3. Why are structured (JSON) logs better than plain text? Give a search that only works with JSON.
4. Why should a container log to stdout instead of a file?
5. How does a request ID help when one click touches five services?
6. Name three things that must never be logged.

## Words you learned

log, log line, log entry, timestamp, UTC, level, TRACE/DEBUG/INFO/WARN/ERROR/FATAL, message, context
field, unstructured, structured, JSON, stdout, stderr, log rotation, request ID, correlation ID,
trace ID, sensitive data, noise
