# Day 3 — Monitoring vs observability

**Why this chapter:** this is the big picture. After today you can say what observability is, how it
differs from monitoring, and what the three pillars are.

---

## 1. Monitoring

**Monitoring** = watching known things and being warned when they go wrong.

- "Tell me when CPU is above 90%."
- "Tell me when the website does not answer."

It answers **questions you thought of in advance**. Like a smoke detector: excellent for fire, useless
for a water leak.

## 2. Observability

**Observability** = how well you can understand what is happening *inside* a system **from the data it
gives out**, including for problems **nobody predicted**.

- "Why are checkouts slow only for users paying with one card type, only since 14:05?"

Nobody wrote an alert for that. But if the system gives out rich enough data, you can still find the answer.

The word comes from control theory: a system is *observable* if you can tell its inner state from its outputs.

| | Monitoring | Observability |
|---|---|---|
| Question | "Is it broken?" | "**Why** is it broken?" |
| Works for | known problems | known **and unknown** problems |
| Typical output | an alert, a red light | the data to investigate |
| Relation | a part of observability | the bigger ability |

They are not rivals: you **monitor** to be warned, and you need **observability** to find the cause.

## 3. Telemetry and signals

- **Telemetry** = data a system sends out about itself (from Greek: "measuring from afar").
- The kinds of telemetry are called **signals**. The three main signals are the **three pillars**:

| Signal | One-line meaning | Hospital | Answers |
|---|---|---|---|
| **Metrics** | numbers measured over time | heart rate graph | **is** something wrong? how much? since when? |
| **Logs** | records of individual events, in words | doctor's notes | **what** exactly happened? **why**? |
| **Traces** | the path of one request through all services | patient's route through departments | **where** did it go wrong or get slow? |

(Newer signals exist too: **profiles** — which line of code uses the CPU — and **events**, but the
three above are the foundation.)

## 4. How telemetry gets from the app to your screen

Every observability system, whatever the tool, has the same four steps:

```
1. INSTRUMENT       2. COLLECT          3. STORE              4. USE
the app produces →  an agent picks  →  a backend keeps   →  dashboards, search,
telemetry           it up / ships it   it and indexes it     alerts for humans
```

| Word | Meaning | MiniShop example |
|---|---|---|
| **Instrumentation** | adding code or an agent so the app produces telemetry | OTel Java agent in the order-service image |
| **Agent** (shipper) | a small program next to the app that collects and sends telemetry | Fluent Bit on every node |
| **Collector** | receives telemetry from many agents/apps, processes and forwards it | Logstash, OTel Collector |
| **Backend** (storage) | stores telemetry and answers queries | Prometheus, Elasticsearch, Jaeger |
| **Frontend** (visualisation) | the UI people use | Grafana, Kibana, Jaeger UI |

## 5. Push vs pull

Two ways telemetry can move:

- **Pull**: the backend visits each app and asks "give me your numbers" (Prometheus does this, it
  "scrapes" every 30 s).
- **Push**: the app (or agent) sends data to the backend on its own (logs and traces usually work this way).

## 6. What good observability gives you

- **Detect** problems early (often before users notice).
- **Find the cause** fast (minutes, not hours).
- **Understand normal behaviour**, so you can see what is abnormal.
- **Learn** after an incident and prevent it next time.
- **Confidence** when you deploy: you see if it got better or worse.

---

## Say it in your own words

1. Explain monitoring vs observability with the smoke-detector example.
2. Name the three pillars and the question each one answers.
3. What are instrumentation, agent, collector and backend? Give one MiniShop example of each.
4. What is the difference between push and pull?

## Words you learned

monitoring, observability, telemetry, signal, three pillars, metrics, logs, traces, profiles,
instrumentation, agent, shipper, collector, backend, visualisation, push, pull, scrape
