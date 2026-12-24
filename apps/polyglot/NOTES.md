# Polyglot app: discussion notes

Discussion phase. Decisions are recorded here as we agree on them; no design yet.

## Goal
Practise: infrastructure, CI/CD, observability, chaos engineering, security.

## Ownership and training (main requirement, 2026-12-01)
The user must have full control: able to walk anyone through how the app is hosted, how it works,
and where/how to read logs, without help.
- Teach each piece before or while building it, not only deliver it.
- The user runs the commands themselves; I explain what and why. All commands go into commands.md.
- Written docs grow with the app: how it's hosted, how a request flows, where every log is.
- Practice drills: something breaks, the user finds it from logs/metrics and fixes it.
- Rehearse the walkthrough: the user explains the system as if to a colleague; I ask questions.

## Stack (agreed)
- Services: 3 Java, 2 Node, 2 Python, 2 .NET, 2 Go
- Frontend: React
- Data: MySQL, Postgres, Redis
- Messaging: RabbitMQ, Kafka

## Hosting (final target)
EKS, kops, AKS

## Strategy: phases (decided 2026-12-01)
1. **Docker host:** development, CI/CD and observability, only what's possible there.
   - Normal deployment only: no blue-green, canary or other deployment patterns.
   - Basic observability only: no fancy dashboards.
2. **kind:** Kubernetes in Docker; first Kubernetes step before real clusters (added 2026-12-02).
3. **kops:** host the application on kops.
4. **AKS:** host the application on AKS.
5. **EKS:** host the application on EKS.

Flow (updated 2026-12-02): **Docker → kind → kops → AKS → EKS**.
The advanced deployment patterns, GitOps, fancy dashboards and the Kubernetes failure scenarios
belong to the Kubernetes phases (2–5).
Open: where kind runs (e.g. on the Docker host).

## Final goal: replicate the organisation's setup (2026-12-01)
- Why kops: the user's organisation runs kops clusters.
- They built a deployer called **"Jarvis"**. It reads environment variables from GitLab CI/CD
  variables, holds templates (deployment.yml, svc.yml, ...), fills them in and deploys to kops.
- The organisation also runs **AKS**, deployed with **Flux CD**.
- **Final goal: replicate that same setup here.** The user will give more details on Jarvis.

## Infrastructure tools per platform (decided 2026-12-02)
| Phase | Platform | Infrastructure | Cluster lifecycle |
|---|---|---|---|
| 1 | Docker host | bash scripts (existing `lab` EC2 scripts) | n/a |
| 2 | kind | bash scripts | bash scripts (kind CLI) |
| 3 | kops | Terraform (AWS network etc.) | kops CLI (create / update / delete) |
| 4 | AKS | Terraform (everything) | Terraform |
| 5 | EKS | Terraform (everything) | Terraform |

- Keep Docker and kind simple: nothing new to learn on the infrastructure side there.
- Existing work: ~/ai-devops/terraform-aws (modules → kops/live → kops/env/{dev,prod}) and kops.sh (`kr`).
- **Infrastructure and CI/CD tools are now decided for all phases.**

## CI and CD tools per platform (updated 2026-12-02)
| Phase | Platform | CI | CD | Why |
|---|---|---|---|---|
| 1 | Docker host | GitLab CI | GitLab CI (SSH + docker compose) | simple start, like the 3-tier app |
| 2 | kind | GitHub Actions | GitHub Actions, or maybe Argo CD (not final) | learn GitHub Actions |
| 3 | kops | GitLab CI | **Jarvis**: our own deploy automation script (GitLab variables + templates) | same as the organisation |
| 4 | AKS | GitLab CI | Flux CD (GitOps) | same as the organisation |
| 5 | EKS | Jenkins | Argo CD (+ Argo Rollouts for canary / blue-green) | learn Jenkins + a third CD style |

- Jarvis will be developed by us, modelled on the organisation's tool (details from the user later).

**EKS purpose (2026-12-01):** practice platform for learning AWS in depth, i.e. the AWS-native
way of running Kubernetes and its surrounding AWS services. kops and AKS mirror the organisation;
EKS is for broadening AWS knowledge.

## Domain
- First suggestion: food delivery (alternatives: event ticketing, digital wallet). User wants something different.
- Judged on DevSecOps, observability, chaos, Kafka + RabbitMQ fit, visual UI:
  - stock trading simulator (paper trading): strongest overall (my recommendation)
  - digital banking: strongest for security, less visual
  - IoT / smart-device telemetry, healthcare appointments, travel booking aggregator
- **Decided (2026-12-01): stock trading simulator (paper trading)**: fake money, simulated market.
- Interactive mock-up: demo/trading-demo.html (watchlist, live chart, order book, market/limit
  orders, positions, behind-the-scenes order flow, chaos switches, monitoring numbers).
  The service split shown there is only an illustration, not decided.

## Development approach (2026-12-01)
- A completely new application (new domain); the Task Manager is NOT reused.
- Only the way of working is the same as for the 3-tier app: write code locally, build/test only on
  the remote machines, each service with its own Dockerfile, compose file and pipeline, Docker host first.
- During development:
  - basic CI/CD: build, test, deploy to Docker
  - application instrumentation (observability) at Docker level: feasible. Instrumentation lives in
    the code, so it carries over unchanged to EKS/kops/AKS; the monitoring tools run as containers too.

## CI/CD (user's list, 2026-12-01)
Agreed (2026-12-01): the user's list plus all suggested additions.

**CI**
- lint / formatting
- secret scanning
- OWASP dependency check (vulnerabilities) + licence check
- source code analysis: quality AND security (SAST)
- tests: unit, integration, contract tests between services
- coverage and quality gates (pipeline fails, not just reports)
- Dockerfile / Kubernetes manifest / Terraform checks
- docker build, image scanning, SBOM, image signing
- clear image versioning / tagging
- image push
- merge request pipelines, code review, branch protection

**CD**
- environments dev → staging → prod; build once, promote the same image
- approval gates before production
- database migrations deployed safely
- configuration and secrets per environment
- pull image, deploy, post-deploy smoke tests
- DAST (attack the running app in staging)
- performance tests with the load generator
- rollback: manual and automatic
- both push-style CD and GitOps (pull from git)
- policy checks at deploy time (e.g. no root, signed images only, limits required)
- notifications and release notes

**Deployment patterns to experience (8)**
recreate, in-place, rolling update, blue-green, canary, A/B testing, shadow (mirroring),
feature flags / dark launch

## Fake load generator (requirement, 2026-12-01)
- Needed for testing: keeps the app busy with fake users/traders so dashboards, chaos tests
  and load tests have real traffic.
- **Main purpose: learning to troubleshoot.** See how much pressure the system takes (CPU spikes,
  memory spikes, slowdowns, things breaking), recognise the pattern, find the cause, know the fix.
- Traffic patterns wanted, e.g.:
  - a normal trading day (market open rush, quiet middle, closing rush)
  - an auspicious-day session (e.g. Muhurat trading on Diwali: short, very heavy spike)
  - day traders vs normal investors (very different behaviour)
- Decided (2026-12-01): the user wants **everything**:
  - both kinds of breakage: problems built into the app (switches) AND infrastructure failures
  - all traffic patterns
  - both drill styles: the user picks a problem and watches, AND a hidden problem they must find
  - a written runbook entry for every scenario (symptoms, how to find it, how to fix it)
  - full scenario list: SCENARIOS.md
- Inspiration: the OpenTelemetry Demo (Astronomy Shop): its load generator keeps fake users busy,
  and feature flags switch on deliberate problems (high CPU, memory leak, failing service, slow
  cache) to practise finding the cause from dashboards, logs and traces.

## Docker host for development
- t3a.medium (4 GB) is not enough.
- Considering **t3a.xlarge** (4 vCPU, 16 GB) or **t3a.2xlarge** (8 vCPU, 32 GB) as a **spot instance**.
- To discuss:
  - spot can be interrupted (2-minute warning): what happens to MySQL, Postgres and Kafka data?
  - t3a instances are burstable: long, CPU-heavy work (builds, Java/.NET startup) uses CPU credits
  - the EC2 lab scripts don't launch spot instances yet

## Observability (discussing, 2026-12-02)
- Three pillars: metrics, logs, traces. **No observability on kind.**
- Tools the user knows: Prometheus & Grafana, Loki & ELK, Kiali & Jaeger.
- Proposal (not decided):
  - **OpenTelemetry** in all services (one standard across 5 languages) + OTel Collector;
    instrumentation carries over unchanged from Docker to every cluster.
  - Metrics: Prometheus + Grafana (+ exporters for MySQL, Postgres, Redis, RabbitMQ, Kafka, hosts) + Alertmanager.
  - Logs: Loki (light) and/or ELK (heavier, full-text search, common in companies).
  - Traces: Jaeger (or Grafana Tempo).
  - Kiali is the Istio service-mesh dashboard, not a tracing tool: only if we use Istio.
  - Per phase: Docker = OTel + Prometheus/Grafana/Loki/Jaeger, basic dashboards; kind = none;
    kops = full stack + Kubernetes metrics; AKS = same, or ELK for logs / mirror the organisation;
    EKS = open-source stack + AWS's own monitoring (CloudWatch Container Insights, X-Ray).
- **Decided for kops and AKS (2026-12-02): Prometheus & Grafana (metrics) + ELK (logs).** Traces there: open.
- Questions: which log tool does the organisation use? Istio + Kiali or not? AWS monitoring on EKS?
  Where do alerts go (email, Slack, dashboard only)?

## Security
Separate file: SECURITY.md (8 areas + 3 questions). To be discussed later.

## Open questions
- Cost: create → practise → destroy, like the EC2 lab?
- One repo per service, or a monorepo?
- Kafka / RabbitMQ: self-hosted in the cluster, or managed on some clouds?
- Docker host: t3a.xlarge or t3a.2xlarge, spot (see above)
- Load generator: what it's for (busy dashboards / find limits / autoscaling), how users behave,
  how it's controlled, where it runs
- Training: pace (one piece per session?) and who runs which commands

## 2026-12-15: MiniShop first
The user decided to build a smaller e-commerce app, **MiniShop** (~/ai-devops/minishop), first.
The trading simulator stays planned for later; nothing here is dropped.
