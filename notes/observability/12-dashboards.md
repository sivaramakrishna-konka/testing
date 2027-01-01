# Day 12 — Dashboards: reading and building

**Why this chapter:** you said: *"I don't know exactly what to check, or how."* This chapter is the
answer: what a dashboard is, how to read a graph, and what a good dashboard shows.

---

## 1. Words

| Word | Meaning |
|---|---|
| **Dashboard** | one page of graphs about one topic, with one time range |
| **Panel** | one box on the dashboard: one query drawn one way |
| **Time series panel** | a line graph over time (the most common) |
| **Stat / single value** | one big number ("Errors: 12") |
| **Gauge / bar gauge** | a value against a maximum ("memory 72% of limit") |
| **Table** | rows of values ("pods with restarts") |
| **Heatmap** | colours for how many values fall in each range over time (latency distributions) |
| **Variable** | a dropdown at the top (service, pod, namespace) that changes all panels |
| **Threshold** | colour change at a value (green < 70 < orange < 90 < red) |
| **Legend** | which line is which |

## 2. How to read a time-series graph

1. **Axes**: x = time, y = the value. **Check the unit** (ms or s? bytes or MiB? per second or total?).
2. **Time range**: last 15 min, 3 h, 7 days. Too short hides the trend, too long hides the spike.
3. **Baseline**: what "normal" looks like (the usual level). Problems are **changes from the baseline**.
4. **Shapes to recognise**:

| Shape | Usually means |
|---|---|
| **spike** (sudden jump and back) | a burst of traffic or errors, a short incident |
| **step** (jumps and stays) | something changed: a deploy, a config change, a new dependency |
| **ramp** (slow climb) | growth or a leak (memory) |
| **saw-tooth** (climb, drop, climb, drop) | leak → crash/restart → leak (or garbage collection) |
| **flat line at a limit** | capped: saturated, throttled |
| **line disappears** | the thing stopped reporting: crashed, replaced, or scraping broke |
| **daily wave** | normal: busy in the day, quiet at night (**seasonality**) |

5. **Correlation vs causation**: two lines moving together doesn't prove one caused the other. Use
   **order in time** (which moved first?) and logs to confirm.

## 3. The 6-step method to find a problem on any dashboard

1. **Set the time range** around the problem, with some normal time before it.
2. **Find the change**: which panel moved first? Note the exact time.
3. **Scope**: everything, one service, or one pod? Use variables / click legend items.
4. **Compare to normal**: the baseline, other replicas, yesterday.
5. **Line up signals** at that time: traffic? errors? latency? memory? restarts? deploy?
6. **Go deeper**: to traces and logs for that service and minute.

## 4. What a good dashboard looks like

Top to bottom, from "is the user OK?" to "why?":

```
┌──────────────────────── MiniShop overview ─────────────────────────┐
│ [Requests/s]   [Error %]   [p95 latency]   [Pods up]  [Restarts]   │  ← big numbers: health at a glance
├────────────────────────────────────────────────────────────────────┤
│ RED per service: requests/s · error % · p95   (one line per service)│  ← which service?
├────────────────────────────────────────────────────────────────────┤
│ USE: CPU per pod · memory % of limit · throttling                   │  ← resources (causes)
├────────────────────────────────────────────────────────────────────┤
│ Dependencies: DB query time · Redis · RabbitMQ queue depth          │
└────────────────────────────────────────────────────────────────────┘
```

Rules:
- **One dashboard = one question / audience** (overview, one service, one database).
- **Most important at the top-left.** People read like a page.
- **Symptoms first, causes below.**
- **Few panels that you act on**, not 60 panels nobody reads.
- **Same time range and labels** everywhere so you can compare.
- Units and thresholds on every panel.

## 5. The errors dashboard: what to check, in order

1. **Errors over time, by service** → which service, since when.
2. **Error rate %** (not just the count) → 10 of 10 failing is worse than 10 of 100 000.
3. **Top error messages** → one message repeated (one cause) or many different (a dependency down)?
4. **Status codes**: 4xx (clients / bad input) vs 5xx (ours).
5. **Same moment as**: a deploy, restarts, memory at limit, a dependency's errors?
6. **Open one error** → its trace / request ID → follow it through other services.

## 6. Grafana vs Kibana dashboards

| | Grafana | Kibana |
|---|---|---|
| Main data | metrics (Prometheus), also logs/traces | logs (Elasticsearch) |
| Best for | RED, USE, trends, alerts | error lists, top messages, "who logged what" |
| Query language | PromQL | KQL (+ Lens drag-and-drop) |

---

## Say it in your own words

1. What is the difference between a panel, a dashboard and a variable?
2. Describe a spike, a step and a saw-tooth, and what each usually means.
3. Walk through the 6 steps for "checkout errors went up".
4. Why should symptoms be at the top of a dashboard and causes below?
5. What are the first three panels you'd put on an errors dashboard?

## Words you learned

dashboard, panel, time series, stat, gauge, table, heatmap, variable, threshold, legend, unit, time range,
baseline, spike, step, ramp, saw-tooth, seasonality, correlation vs causation, top-left rule
