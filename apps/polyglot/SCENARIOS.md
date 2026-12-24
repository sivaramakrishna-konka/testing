# Failure scenario catalogue

Every way we plan to stress or break the trading app, so you can practise finding and fixing it.
Each scenario will later get a runbook entry: **symptoms → how to find it → root cause → fix → prevention**.
How each one is triggered (app switch, script, load pattern) is decided later; this is the "what".

Legend for "where you'd notice it first": 📈 metrics · 📜 logs · 🔗 traces · 👤 users / UI · 🚨 alerts

---

## 1. Traffic patterns (load generator)

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| T1 | Normal trading day | Market-open rush, quiet middle, closing rush | 📈 |
| T2 | Auspicious-day session (e.g. Muhurat trading) | Short, very heavy spike: everyone trades in one hour | 📈 🚨 |
| T3 | Market crash / panic selling | Everyone sells at once; one side of the order book empties | 📈 👤 |
| T4 | News spike on one stock | Traffic concentrates on one symbol: a hot partition / hot key | 📈 🔗 |
| T5 | Day traders vs investors | Many small, fast orders vs few large ones | 📈 |
| T6 | Price-watchers only | Heavy reads, almost no writes: tests caching | 📈 |
| T7 | Slow ramp to the limit | Increase users until something breaks: find the first bottleneck | 📈 🚨 |
| T8 | Sudden 10× burst | Instant spike: autoscaling too slow? queues pile up? | 📈 🚨 |
| T9 | Soak test (hours) | Steady load for hours: slow leaks and growth show up | 📈 |
| T10 | Login storm | Everyone logs in at once (market open): auth service and DB under pressure | 📈 📜 |
| T11 | Bot abuse | One user sends thousands of requests: rate limiting needed | 📜 🚨 |
| T12 | Quiet weekend | Near-zero traffic: does anything misbehave when idle (timeouts, scale to zero)? | 📈 |

## 2. Application code (switches built into the services)

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| A1 | CPU hog | One service burns CPU in a loop: everything on that node slows | 📈 |
| A2 | Memory leak | Memory grows until the container is killed (OOMKilled) and restarts | 📈 📜 |
| A3 | Slow endpoint | One API call takes seconds: users wait, requests time out upstream | 🔗 👤 |
| A4 | Random errors | A service fails 10% of requests | 📈 📜 🔗 |
| A5 | Crash loop | Service crashes on start: restarts forever | 📜 🚨 |
| A6 | Bad deploy | New version has a bug: errors start right after a release | 📈 📜 |
| A7 | Thread / connection pool exhaustion | Too few workers or DB connections: requests queue, then time out | 📈 🔗 |
| A8 | Unhandled exception on certain input | Only some orders fail (e.g. one stock, one quantity) | 📜 🔗 |
| A9 | Infinite retries | A client retries forever and amplifies the problem (retry storm) | 📈 📜 |
| A10 | Missing timeout | A call hangs forever and blocks other work | 🔗 |
| A11 | Log flood | A service logs megabytes per second: disk and log system under pressure | 📜 📈 |
| A12 | Wrong config / feature flag | Wrong value deployed: wrong behaviour, not a crash | 👤 📜 |
| A13 | Data bug | Wrong balance or position after a trade: correctness, not availability | 👤 |
| A14 | Slow startup | Service takes minutes to become ready: deploys and scaling are slow | 📜 📈 |

## 3. Language runtimes (each language fails differently)

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| R1 | Java: long garbage-collection pauses | Requests freeze for seconds every so often | 📈 🔗 |
| R2 | Java: heap too small / too large for the container | OutOfMemoryError, or killed by the container limit | 📜 📈 |
| R3 | Node.js: blocked event loop | One slow piece of code stalls every request in that service | 📈 🔗 |
| R4 | Node.js: unhandled promise rejection | Process exits unexpectedly | 📜 |
| R5 | Python: blocking call in async code | Throughput collapses under load | 📈 🔗 |
| R6 | Python: one process can't use more cores | CPU stuck at "one core busy" while others idle | 📈 |
| R7 | .NET: thread pool starvation | Requests queue although CPU looks low | 📈 🔗 |
| R8 | Go: goroutine leak | Goroutine count and memory grow forever | 📈 |
| R9 | Go: data race / panic | Random crash under concurrency | 📜 |

## 4. Databases (MySQL, Postgres)

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| D1 | Database down | Every write fails; reads fail where there's no cache | 📜 🚨 👤 |
| D2 | Slow query / missing index | One query scans a whole table: latency climbs with data size | 🔗 📈 |
| D3 | Too many connections | New connections refused | 📜 |
| D4 | Lock contention / deadlock | Concurrent orders on the same account block each other | 📜 🔗 |
| D5 | Disk full | Database stops accepting writes | 📜 🚨 |
| D6 | Replication lag (if we add replicas) | Users see old data after a write | 👤 |
| D7 | Wrong password / expired secret | Service can't connect after a secret rotation | 📜 |
| D8 | Failed migration | Schema change breaks a deploy halfway | 📜 |
| D9 | Data loss and restore | Volume lost: practise restoring from backup | 🚨 |

## 5. Cache (Redis)

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| C1 | Redis down | Order book stale, sessions lost, everything falls back to the DB | 📜 📈 👤 |
| C2 | Cache stampede | Cache empties and every request hits the DB at once | 📈 |
| C3 | Memory full / evictions | Keys disappear unexpectedly | 📈 |
| C4 | Hot key | One stock's order book key overloaded | 📈 |
| C5 | Stale data | Cache not cleared after a change: users see old numbers | 👤 |

## 6. Messaging (Kafka, RabbitMQ)

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| M1 | Kafka consumer lag | Consumers fall behind: prices and trades show late | 📈 👤 |
| M2 | Kafka broker down | Producers fail or retry; partitions move | 📜 🚨 |
| M3 | Consumer group rebalancing loop | Consumers keep restarting: processing stops and starts | 📜 📈 |
| M4 | Poison message | One bad message crashes the consumer again and again | 📜 |
| M5 | Duplicate / out-of-order messages | A trade processed twice: wrong balance | 👤 📜 |
| M6 | RabbitMQ queue backlog | Notifications delayed for minutes | 📈 |
| M7 | RabbitMQ down | Jobs can't be queued; producers must handle it | 📜 |
| M8 | Dead-letter queue filling up | Failing jobs silently parked | 📈 |
| M9 | Disk full on the broker | Broker stops accepting messages | 🚨 📜 |

## 7. Network

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| N1 | Added latency between services | Everything slower; timeouts appear | 🔗 |
| N2 | Packet loss | Random failures and retries | 📜 🔗 |
| N3 | DNS failure | Services can't find each other | 📜 |
| N4 | Network partition | Part of the system can't reach another part | 📜 🔗 🚨 |
| N5 | Firewall / security group mistake | One service suddenly can't reach a DB | 📜 |
| N6 | TLS certificate expired | HTTPS and service-to-service calls fail | 📜 👤 |
| N7 | Load balancer health checks failing | Healthy instances removed from traffic | 📈 🚨 |

## 8. Containers and hosts

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| H1 | Container killed (OOMKilled) | Restarts; requests in flight lost | 📜 📈 |
| H2 | CPU throttling | Container hits its CPU limit: slow but not "busy" | 📈 |
| H3 | Disk full on the host | Containers can't write logs or data | 🚨 📜 |
| H4 | Host reboot / spot instance interrupted | Everything on it disappears for minutes | 🚨 |
| H5 | Clock skew | Tokens rejected, logs in wrong order | 📜 |
| H6 | Image pull failure | New containers can't start | 📜 |
| H7 | Too many open files / processes | Strange errors under load | 📜 |

## 9. Kubernetes (EKS, kops, AKS)

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| K1 | Pod deleted / crash loop | Restarts; does traffic keep flowing? | 📜 📈 |
| K2 | Node failure / drained | Pods rescheduled elsewhere | 🚨 📈 |
| K3 | Pending pods (no capacity) | Scaling up can't place pods | 📜 🚨 |
| K4 | Readiness / liveness probe misconfigured | Healthy pods restarted, or broken pods get traffic | 📈 📜 |
| K5 | Autoscaler too slow / wrong metric | Spike arrives before new pods are ready | 📈 |
| K6 | Resource requests/limits wrong | Throttling, OOM, or wasted nodes | 📈 |
| K7 | ConfigMap / Secret changed | Pods don't pick it up, or pick up a bad value | 📜 |
| K8 | Rolling update stuck | New version never becomes ready | 📜 |
| K9 | Persistent volume problems | Stateful pod can't start on a new node | 📜 |
| K10 | Ingress / service misrouting | Traffic goes to the wrong place or nowhere | 👤 📜 |
| K11 | Cluster DNS overloaded | Random lookup failures under load | 📜 🔗 |

## 10. Cloud

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| CL1 | Availability zone outage | Half the nodes gone | 🚨 |
| CL2 | Quota / limit reached | Can't create more nodes or IPs | 📜 |
| CL3 | Spot capacity gone | Nodes reclaimed and not replaced | 🚨 |
| CL4 | Cloud permissions (IAM) changed | A service can't read secrets or storage | 📜 |
| CL5 | Cost spike | Something scaled up and stayed up | 📈 |

## 11. Security

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| S1 | Brute-force logins | Many failed logins from one IP | 📜 🚨 |
| S2 | Stolen / replayed token | Same token from two places | 📜 |
| S3 | Vulnerable dependency found | Scanner flags a library: patch and redeploy | 🚨 |
| S4 | Secret leaked into a log or repo | Rotate it everywhere | 📜 |
| S5 | Unusual trading pattern (fraud) | Fraud check should catch it | 📜 🚨 |
| S6 | Privilege misuse | A service calls an API it shouldn't | 📜 |
| S7 | Container running as root / with a vulnerability | Policy blocks the deploy | 🚨 |

## 12. CI/CD and deployments

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| P1 | Failed pipeline (tests, build) | Nothing deploys | 🚨 |
| P2 | Bad release reaches production | Errors after deploy: roll back | 📈 📜 |
| P3 | Incompatible versions | New service version talks a different API than the old one | 📜 🔗 |
| P4 | Deploy during peak traffic | Users affected while pods restart | 📈 👤 |
| P5 | Rollback itself fails | Old image missing or database already migrated | 📜 |

## 13. Observability itself

| # | Scenario | What happens | Notice first |
|---|---|---|---|
| O1 | Missing logs / metrics | A service stops reporting: blind spot | 📈 |
| O2 | Too many metric labels | The monitoring system itself overloads | 📈 |
| O3 | Alert fatigue | Too many noisy alerts: real ones ignored | 🚨 |
| O4 | Broken trace context | Traces stop at one service: hard to follow a request | 🔗 |

---

**Count: 104 scenarios in 13 groups.** We'll add more as we discover them. The best
ones come from real problems we hit while building.
