# Day 14 — Incidents, troubleshooting, RCA

**Why this chapter:** this is what all the previous chapters are *for*. When something breaks: how to
handle it calmly, find the cause, and make sure it doesn't happen again.

---

## 1. What is an incident

An **incident** = an unplanned event that hurts (or may hurt) the service: outage, errors, slowness,
data problem, security event.

### Incident lifecycle

```
DETECT → TRIAGE → MITIGATE → RESOLVE → LEARN (postmortem / RCA)
```

| Phase | Goal | Example |
|---|---|---|
| **Detect** | know it's happening | alert fires: checkout errors 30% |
| **Triage** | how bad, who's affected, who handles it | all users, severity 1, on-call takes it |
| **Mitigate** | **stop the pain first**, even before knowing the cause | roll back the deploy, restart, scale up, switch off a feature |
| **Resolve** | fix the real cause | fix the bug, raise the limit, fix the config |
| **Learn** | understand and prevent | write the RCA, do the action items |

Key lesson: **mitigate first, investigate after.** Rolling back in 2 minutes beats debugging for an hour
while customers suffer.

### Time metrics for incidents

| Term | Meaning |
|---|---|
| **MTTD** — mean time to detect | from problem start to someone knowing |
| **MTTA** — mean time to acknowledge | from alert to a human responding |
| **MTTR** — mean time to recover/resolve | from start to service working again |
| **MTBF** — mean time between failures | how often things break |

Good observability **lowers MTTD and MTTR**: that is its business value.

## 2. The troubleshooting method

1. **Symptom** — what exactly is wrong, for whom, since when? Write it down.
2. **Scope** — all users or some? all services or one? all pods or one?
3. **What changed?** — deploys, config, traffic, dependencies, infrastructure. Most incidents follow a change.
4. **Signals** — metrics (what/when) → traces (where) → logs (why).
5. **Hypothesis** — one explanation that fits **all** the facts.
6. **Test it** — find evidence that proves or disproves it. Change **one thing at a time**.
7. **Fix and confirm** — the same graph that showed the problem shows it gone.
8. **Write it down** — timeline, cause, fix.

Traps to avoid: guessing without evidence; fixing the **symptom** (restarting forever) instead of the
**cause**; changing many things at once (you won't know what worked); trusting one signal only.

## 3. Root cause analysis (RCA)

**RCA** = finding the deepest cause you can change, not just the first thing that broke.

### The 5 Whys

Ask "why?" until you reach something you can fix in the system or process:

```
Checkout failed.                  Why? → order-service returned 500.
order-service returned 500.       Why? → it couldn't reach payment-service.
payment-service unreachable.      Why? → its pod was OOMKilled repeatedly.
OOMKilled.                        Why? → memory limit 128 Mi, new version needs 200 Mi.
Limit not updated.                Why? → no load test before release; no memory alert.
→ root causes: missing load test step, missing memory alert (process), low limit (config)
```

### Root cause vs contributing factors vs trigger

| | Meaning |
|---|---|
| **Trigger** | what started it (the deploy) |
| **Root cause** | the underlying reason (limit too low for the new version) |
| **Contributing factors** | what made it worse or slower to fix (no alert, unclear logs, on-call didn't know the service) |

### Blameless postmortem

The written RCA is often called a **postmortem**. **Blameless** means: we ask "what in our system or
process allowed this?", never "who messed up?". People hide mistakes when they fear blame; then nobody learns.

### RCA template

```
Title:
Date, duration:
Impact:            who and what was affected, how much
Detection:         how we found out, and how long it took (MTTD)
Timeline:          hh:mm  event (first symptom, alert, actions, fix)
Root cause:
5 whys:
Contributing factors:
Resolution:        what fixed it (MTTR)
Action items:      owner — change — prevents or detects it next time
What went well:
```

A real one we wrote (logs stopped reaching Elasticsearch, HTTP 403 → 429) is in
`minishop/k8s/observability/learning/README.md`, module 12.

---

## Say it in your own words

1. Name the five phases of an incident. Why does mitigation come before the real fix?
2. What are MTTD and MTTR, and how does observability improve them?
3. Walk through the 8 troubleshooting steps for "the shop is slow".
4. Do a 5 Whys for "notifications stopped being sent".
5. What is the difference between a trigger, a root cause and a contributing factor?
6. Why must postmortems be blameless?

## Words you learned

incident, detect, triage, mitigate, resolve, rollback, severity, MTTD, MTTA, MTTR, MTBF, hypothesis,
symptom vs cause, RCA, 5 whys, trigger, root cause, contributing factor, postmortem, blameless, action item
