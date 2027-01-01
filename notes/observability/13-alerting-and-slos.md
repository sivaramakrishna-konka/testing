# Day 13 — Alerting, SLI, SLO, SLA

**Why this chapter:** nobody watches dashboards all day. Alerts call a human when needed. Bad alerts
wake people for nothing; good ones catch real problems early. Today: how alerting works and how
"good enough" is defined.

---

## 1. Alert words

| Word | Meaning |
|---|---|
| **Alert rule** | a condition on data: "error rate > 5%" |
| **Threshold** | the value that triggers it (5%) |
| **For / duration** | how long it must stay true before firing ("for 5 minutes") — avoids alerts on short blips |
| **States** | **inactive** → **pending** (true, waiting for the duration) → **firing** → **resolved** |
| **Severity** | how urgent: *critical* (wake someone now), *warning* (look today), *info* |
| **Notification channel** | where it goes: email, Slack, Teams, SMS, phone call (PagerDuty, Opsgenie) |
| **Silence** | mute alerts for a while (planned maintenance) |
| **Grouping / deduplication** | 30 pods failing → **one** message, not 30 |
| **Routing** | which team gets which alert |
| **On-call** | the person responsible for answering alerts this week |
| **Runbook** (playbook) | a document per alert: what it means, how to check, how to fix |

## 2. What makes a good alert

- **Actionable**: someone must do something. If the answer is "ignore it", delete the alert.
- **Symptom-based**: alert on what users feel (errors, latency, service down, orders not coming in),
  not on every cause (CPU 85% may be completely fine).
- **Urgent only when urgent**: page at night only for user-facing impact.
- **Has a runbook link and a dashboard link.**
- **Clear text**: "order-service error rate 12% (threshold 5%) for 5 min — runbook: …".

**Alert fatigue**: too many noisy alerts → people start ignoring them → they miss the real one. It is
one of the most common failures of monitoring.

## 3. SLI, SLO, SLA — defining "good enough"

| Term | What | Example |
|---|---|---|
| **SLI** — Service Level **Indicator** | a measurement of user experience | % of checkout requests that succeed in under 1 s |
| **SLO** — Service Level **Objective** | the **target** for the SLI (internal goal) | 99.5% over 30 days |
| **SLA** — Service Level **Agreement** | a **promise to customers**, with penalties if broken | 99% or the customer gets money back |

SLA ≤ SLO: you aim higher internally than you promise.

### Error budget

If the SLO is 99.5%, then **0.5% of requests may fail** — that is the **error budget**.
- Budget left → you can ship features and take risks.
- Budget used up → slow down, focus on reliability.
- **Burn rate**: how fast you are spending the budget. A modern alert: "at this burn rate, the month's
  budget is gone in 2 days" — better than a fixed threshold.

## 4. Alert examples for MiniShop

| Alert | Condition | Severity |
|---|---|---|
| Checkout failing | order-service 5xx rate > 5% for 5 min | critical |
| Service down | a deployment has 0 available replicas for 2 min | critical |
| Slow checkout | order-service p95 > 2 s for 10 min | warning |
| Crash loop | a pod restarted more than 3 times in 15 min | warning |
| Memory close to limit | container memory > 90% of limit for 10 min | warning |
| No orders | 0 orders in 30 min during the day | critical (business alert) |
| Logs stopped | no new log documents for 10 min | warning (observability itself broke) |
| Disk almost full | node disk > 85% | warning |

Also: **Watchdog** / "dead man's switch" — an alert that fires *all the time* on purpose; if it stops
arriving, your alerting system itself is broken.

---

## Say it in your own words

1. What do "for 5 minutes" and "pending" mean in an alert rule?
2. Why alert on symptoms rather than causes? Give one of each.
3. What is alert fatigue and why is it dangerous?
4. Define SLI, SLO and SLA with a MiniShop example. Which one has money attached?
5. The SLO is 99.9% of 1 000 000 requests. How big is the error budget?

## Words you learned

alert rule, threshold, duration, pending, firing, resolved, severity, notification channel, silence,
grouping, deduplication, routing, on-call, runbook, actionable, symptom-based alert, alert fatigue, SLI,
SLO, SLA, error budget, burn rate, watchdog, dead man's switch
