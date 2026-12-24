# MiniShop

A small e-commerce app for practising Docker, CI/CD, Kubernetes and observability.
Separate from the trading simulator in `../polyglot` (kept for later).

Live (dev server): http://docker.konka.tech

## Architecture

```mermaid
flowchart LR
    browser([Browser])

    subgraph ui [Frontend]
        fe["frontend<br/>React + nginx :8080"]
    end

    gw["gateway<br/>Java · Spring Cloud Gateway :8080<br/>routing · JWT check · X-Request-Id"]

    subgraph backend [Backend services]
        us["user-service<br/>Java :8081"]
        ps["product-service<br/>Node.js :3000"]
        cs["cart-service<br/>Go :8083"]
        os["order-service<br/>Java :8082"]
        pay["payment-service<br/>Python :8000"]
        nw["notification-worker<br/>Python"]
    end

    subgraph data [Data layer]
        mysql[("MySQL<br/>users")]
        mongo[("MongoDB<br/>products")]
        redis[("Redis<br/>carts")]
        pg[("Postgres<br/>orders")]
        mq{{"RabbitMQ<br/>order.placed"}}
    end

    browser -->|"http :80"| fe
    fe -->|"/api/*"| gw
    gw -->|"/api/auth/**"| us
    gw -->|"/api/products/**"| ps
    gw -->|"/api/cart/**"| cs
    gw -->|"/api/orders/**"| os
    gw -->|"/api/locations/**"| pay

    us --> mysql
    ps --> mongo
    cs --> redis
    os --> pg

    os -.->|"read + clear cart"| cs
    os -.->|"real price + stock"| ps
    os -.->|"/internal/payments/charge"| pay
    os -->|publish| mq
    mq -->|consume| nw

    classDef java fill:#fde2c8,stroke:#c66a00,color:#222
    classDef node fill:#d9f2d9,stroke:#3c873a,color:#222
    classDef go fill:#d4f1f9,stroke:#00799c,color:#222
    classDef python fill:#e3e8f8,stroke:#3768a8,color:#222
    classDef web fill:#f3e3f7,stroke:#8a3fa0,color:#222
    class gw,us,os java
    class ps node
    class cs go
    class pay,nw python
    class fe web
```

Solid arrows: requests routed by the gateway, and each service's own database. Dotted arrows:
order-service calling other services directly during checkout (they never go through the gateway).
Colours: orange Java · green Node.js · blue Go · indigo Python · purple frontend.

<details>
<summary>Plain-text version (for terminals)</summary>

```
browser ──:80──▶ frontend (React + nginx)
                   │  /api/*
                   ▼
                 gateway (Java, Spring Cloud Gateway)   routing · JWT check · request IDs · access log
                   ├─ /api/auth/**       ─▶ user-service    (Java)   ─▶ MySQL     users
                   ├─ /api/products/**   ─▶ product-service (Node)   ─▶ MongoDB   catalogue
                   ├─ /api/cart/**       ─▶ cart-service    (Go)     ─▶ Redis     carts
                   ├─ /api/orders/**     ─▶ order-service   (Java)   ─▶ Postgres  orders
                   │                          │  calls cart, product and payment services directly
                   │                          └─▶ RabbitMQ "order.placed" ─▶ notification-worker (Python)
                   └─ /api/locations/**  ─▶ payment-service (Python)   countries, PIN lookup
                                              + /internal/payments/charge (mock; only order-service can call it)
```

</details>

| Service | Language | Port | Data | Job |
|---|---|---|---|---|
| frontend | React 19 + nginx | 8080 (host 80) | – | shop UI; nginx sends `/api/*` to the gateway |
| gateway | Java 25, Spring Boot 4.2, Spring Cloud Gateway | 8080 | – | one entry point: routes, checks JWT, adds `X-User-*` and `X-Request-Id` |
| user-service | Java, Spring Boot 4.2 | 8081 | MySQL 8.4 | sign up, log in (BCrypt), issues JWT |
| product-service | Node 22, Express 5 | 3000 | MongoDB 8 | 64 products / 8 categories, search, sort |
| cart-service | Go 1.27 | 8083 | Redis 8 | cart per user (Redis hash, 7-day expiry) |
| order-service | Java, Spring Boot 4.2 | 8082 | Postgres 17 | checkout, order history, publishes events |
| payment-service | Python 3.13, FastAPI | 8000 | – | mock card payments, countries, all Indian PIN codes |
| notification-worker | Python (same image) | – | RabbitMQ 4 | consumes `order.placed`, "sends" the email (log) |

## How a checkout flows

```mermaid
sequenceDiagram
    autonumber
    actor B as Browser
    participant N as frontend (nginx)
    participant G as gateway
    participant O as order-service
    participant C as cart-service
    participant P as product-service
    participant Pay as payment-service
    participant DB as Postgres
    participant MQ as RabbitMQ
    participant W as notification-worker

    B->>N: POST /api/orders (address, card) + JWT
    N->>G: /api/orders
    G->>G: verify JWT, strip caller's X-User-*, add X-User-Id + X-Request-Id
    G->>O: POST /api/orders
    O->>C: get cart (X-User-Id)
    O->>P: real price + stock of each item
    alt not enough stock
        O-->>B: 409 Conflict ("only N left")
    else in stock
        O->>DB: save order PENDING_PAYMENT
        O->>Pay: POST /internal/payments/charge
        alt card declined
            Pay-->>O: declined
            O->>DB: status PAYMENT_FAILED
            O-->>B: 402 Payment Required
        else card approved
            Pay-->>O: approved
            O->>DB: status PAID
            O-)MQ: publish order.placed
            MQ-)W: deliver (queue notifications)
            W->>W: log confirmation email
            O->>C: clear cart
            O-->>B: 201 Created (order PAID)
        end
    end
```

1. Browser `POST /api/orders` with address + card → nginx → **gateway**.
2. Gateway verifies the JWT, removes any `X-User-*` headers the caller sent, adds
   `X-User-Id/Email/Name` and an `X-Request-Id`, forwards to **order-service**.
3. order-service reads the cart from **cart-service**, then the *real* price and stock of each item
   from **product-service** (prices in the cart or from the browser are never trusted).
4. It saves the order as `PENDING_PAYMENT` in Postgres, and calls **payment-service**
   `/internal/payments/charge`.
5. Declined → order `PAYMENT_FAILED`, browser gets 402. Approved → order `PAID`.
6. order-service publishes `order.placed` to RabbitMQ (exchange `orders` → queue `notifications`);
   **notification-worker** picks it up and logs the confirmation email.
7. order-service empties the cart.

The same `X-Request-Id` appears in the logs of every service involved (see "Logs" below).

## Security in this version

- Passwords: BCrypt hashes in MySQL, never the password.
- JWT (HS256, 24 h), signed by user-service and checked by the gateway with the same `JWT_SECRET`.
- Backends trust `X-User-Id` only because they are reachable from the gateway alone; the gateway
  strips those headers from incoming requests (test: `curl -H 'X-User-Id: 1' .../api/cart` → 401).
- `/internal/**` has no gateway route: the payment endpoint can't be called from outside (→ 404).
- Cards: mock only. Full number and CVV are never stored or logged, only brand + last 4.
- Secrets live in `.env` (mode 600), not in compose or code. Never put `.env` in git.
- Containers run as non-root users. Only port 80 is published.
- Lab shortcuts to fix later: token in localStorage, no HTTPS, no rate limiting on login.

## Test data

| What | Value |
|---|---|
| Approved cards | **any** 12–19 digit number (mock: no Luhn checksum), e.g. `4111 1111 1111 1111` |
| Declined cards | `4000 0000 0000 0002` (card declined), `4000 0000 0000 9995` (insufficient funds) |
| Expiry / CVV | any future MM/YY, any 3 digits (4 for Amex) |
| PIN codes | **all 19,238 Indian PIN codes** (155k areas), from GeoNames (CC BY 4.0). Rebuild with `payment-service/tools/build_pincodes.py` |

## Folder layout

```
minishop/
├── docker-compose.yml     all 13 containers
├── .env                   secrets (generated, mode 600) · .env.example = template
├── frontend/              React (src/pages/*.jsx) + nginx.conf
├── gateway/               Java: RoutesConfig, JwtAuthFilter, AccessLogFilter
├── user-service/          Java: AuthController, TokenService, db/migration/V1__users.sql
├── order-service/         Java: OrderService (checkout steps), Clients, OrderEvents, V1__orders.sql
├── product-service/       Node: src/server.js (search), src/seed.js (catalogue, SEED_VERSION)
├── cart-service/          Go: main.go
├── k8s/
│   ├── kind/              kind cluster on the dev server: kind.sh create|delete|load|deploy|undeploy
│   ├── manifests/         plain Kubernetes YAML, one folder per service (cart/, user/, mysql/, ...)
│   ├── kustomize/         the same with kustomize: base/ + overlays/kind
│   ├── helm/              the same as a Helm chart: minishop/ + values-kind.yaml + values-secrets.yaml
│   └── observability/     obs.sh + values per phase: metrics/ (day 1); logs/, traces/ later — see "Observability"
└── payment-service/       Python: app.py (payments, locations), worker.py,
                           data/pincodes.json.gz (all PINs), tools/build_pincodes.py
```

## Deploy to the dev server

The laptop has no Docker: code is copied to the dev server (`dev` = `ssh ec2-user@docker.konka.tech`)
and built there.

```bash
cd ~/ai-devops/minishop
rsync -av --delete --exclude node_modules --exclude dist --exclude target ./ ec2-user@docker.konka.tech:~/minishop/
dev 'cd ~/minishop && docker compose up -d --build'      # or: dev, then cd ~/minishop && docker compose up -d --build
dev 'cd ~/minishop && docker compose ps'                 # all "healthy" (notification-worker has no healthcheck)
```

Startup order (healthchecks): databases → backend services → gateway → frontend. A first build takes
~5 minutes (Maven/npm/Go downloads); later builds reuse the cache.

## Logs

On the server (`dev`, then `cd ~/minishop`):

| What | Command |
|---|---|
| every API request: path, service, status, ms | `docker compose logs -f gateway` |
| one service | `docker compose logs -f order-service` (or any service name) |
| confirmation "emails" | `docker compose logs -f notification-worker` |
| follow ONE request through all services | `docker compose logs \| grep <X-Request-Id>` (the ID is in the gateway log and in the browser's response headers) |

On Kubernetes this becomes Fluent Bit → Logstash → Elasticsearch → Kibana (planned, see "Observability").

## Look inside the data stores

```bash
docker compose exec mysql    sh -c 'mysql -uminishop -p"$MYSQL_PASSWORD" users -e "select id,name,email,created_at from users"'
docker compose exec postgres psql -U minishop -d orders -c "select id,status,total,card_last4,created_at from orders"
docker compose exec mongo    mongosh minishop --quiet --eval 'db.products.countDocuments()'
docker compose exec redis    redis-cli keys 'cart:*'
docker compose exec rabbitmq rabbitmqctl list_queues name messages consumers
```

RabbitMQ web UI (port 15672) is not published. To look at it, add
`ports: ["127.0.0.1:15672:15672"]` under `rabbitmq` (localhost only, still closed to the internet),
run `docker compose up -d rabbitmq`, then from the laptop open an SSH tunnel and browse
http://localhost:15672 (user `minishop`, password `RABBITMQ_PASSWORD` from `.env`):

```bash
ssh -L 15672:127.0.0.1:15672 ec2-user@docker.konka.tech
```

## Observability (planned, decided 2026-12-19)

**Study guide:** [k8s/observability/learning/README.md](k8s/observability/learning/README.md): how observability
works, every component's flow and checks, PromQL / KQL, reading and building Grafana + Kibana dashboards,
troubleshooting playbook, break-and-find drills, RCA (with a worked example from our own incident).

Goal: see **metrics, logs and traces** for MiniShop on the **kind cluster on the dev server**
(no other environment for now). Status: **stack decided; kernel settings automated; OTel agents baked into the images
(all 7 services incl. Go cart-service; switched off until the collector exists, day 6); metrics stack installed (day 1);
logging stack files written and tested, ready to install.**

### Decisions

| Signal | Tool | Why this one |
|---|---|---|
| Metrics | **Prometheus + Grafana** (`kube-prometheus-stack` chart) | standard for Kubernetes; one chart brings Prometheus, Grafana, Alertmanager, node-exporter, kube-state-metrics |
| Logs | pods → **Fluent Bit** (DaemonSet) → **Logstash** → **Elasticsearch** → **Kibana** | Fluent Bit: light (~30 MB/node), vendor-neutral, default on EKS/GKE, works on kind → kops → AKS → EKS. Logstash: to learn parsing/enrichment |
| Traces | **Jaeger**, storage in the **same Elasticsearch** | one storage system for logs + traces; traces survive restarts |
| Instrumentation | **OpenTelemetry (OTel)** + an **OTel Collector** between apps and Jaeger | vendor-neutral; apps know one address; batching/retries/sampling in one place |
| Not now | Kiali | only works with the Istio service mesh; maybe later, after Istio |

### Architecture

```mermaid
flowchart LR
    subgraph app [minishop namespace]
        svc["frontend · gateway · user · product · cart<br/>order · payment · notification-worker"]
    end

    subgraph metrics [monitoring namespace]
        prom["Prometheus"]
        graf["Grafana"]
    end

    subgraph logs [logging namespace]
        fb["Fluent Bit<br/>DaemonSet"]
        ls["Logstash"]
        es[("Elasticsearch")]
        kib["Kibana"]
    end

    subgraph traces [tracing namespace]
        otel["OTel Collector"]
        jae["Jaeger<br/>collector + UI"]
    end

    svc -->|"/metrics (scraped)"| prom
    svc -->|"stdout JSON logs"| fb
    svc -->|"OTLP spans"| otel

    prom --> graf
    fb --> ls --> es --> kib
    otel --> jae -->|"trace storage"| es
    es -.->|"data source"| graf
    jae -.->|"data source"| graf
```

<details>
<summary>Plain-text version (for terminals)</summary>

```
minishop pods ──/metrics──▶ Prometheus ──▶ Grafana ◀── (data sources: Elasticsearch, Jaeger)
              ──stdout────▶ Fluent Bit ──▶ Logstash ──▶ Elasticsearch ──▶ Kibana
              ──OTLP──────▶ OTel Collector ──▶ Jaeger ──▶ Elasticsearch (trace storage)
```

</details>

The three signals are joined by **`trace_id`**: every log line carries it, so from a slow trace in
Jaeger/Grafana you jump straight to that request's logs. (Today's `X-Request-Id` is the simple version
of this; OTel's `traceparent` header replaces it as the real one.)

### Instrumentation per service

| Service | Language | Traces (OTel) | Metrics endpoint |
|---|---|---|---|
| gateway, user-service, order-service | Java | OTel Java agent (JVM flag, no code) | Spring Actuator + Micrometer `/actuator/prometheus` |
| product-service | Node | `@opentelemetry/auto-instrumentations-node` | `prom-client` |
| payment-service, notification-worker | Python | `opentelemetry-instrument` (no code) | `prometheus_client` |
| cart-service | Go | **manual** OTel SDK (handlers + Redis), done | `client_golang` |
| MySQL, Postgres, Mongo, Redis | – | – | exporters (sidecar or separate pod) |
| RabbitMQ | – | trace context passes in message headers (order → notification) | built-in Prometheus plugin |

All apps also switch to **JSON logs with `trace_id`** so Logstash/Elasticsearch can index the fields.

### Phases

| Phase | What | App code changes? |
|---|---|---|
| 0 | Prep: host `vm.max_map_count`, namespaces, Helm repos, `k8s/observability/` folder | no |
| 1 | `kube-prometheus-stack` → app `/metrics` → exporters → ServiceMonitors → dashboards | small (metrics libraries) |
| 2 | ECK operator (Elasticsearch + Kibana) → Logstash → Fluent Bit → JSON logging in apps | small (log format) |
| 3 | OTel Collector + Jaeger (ES storage) → OTel agents/SDKs in apps → `trace_id` in logs | yes (Go most) |
| 4 | Join it up: Grafana data sources (ES, Jaeger), trace → logs links, alerts | no |

Each phase must work on its own before the next one starts. Observability tools are installed from their
**upstream Helm charts in their own namespaces**, not inside the minishop chart.

### How we instrument (decided 2026-12-19)

**Approach (user's choice): the OTel agent goes into each image**, configured only by standard `OTEL_*`
environment variables. Not the OTel Operator for now: every piece is visible in our own files, no
cert-manager + operator to install every morning, and the same images work in compose, kind, kops, AKS
and EKS. **Day 9** tries the Operator on product-service as a comparison.

**Done (2026-12-19): agents are in the images, switched OFF by default.** Each Dockerfile sets:

```
OTEL_SDK_DISABLED=true                    # the switch; deployments set false once the collector exists
OTEL_SERVICE_NAME=<service>               # name shown in Jaeger (notification-worker overrides it)
OTEL_TRACES_EXPORTER=otlp
OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
OTEL_METRICS_EXPORTER=none                # metrics go through Prometheus /metrics instead
OTEL_LOGS_EXPORTER=none                   # logs go through Fluent Bit instead
```

To switch tracing on (day 6), the Helm values add only:

```
OTEL_SDK_DISABLED=false
OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector.tracing:4318
OTEL_RESOURCE_ATTRIBUTES=deployment.environment=kind
```

| Image | What was added |
|---|---|
| gateway, user-service, order-service | `opentelemetry-javaagent.jar` v2.34.0 via `ADD --checksum` (build fails if the file changes); ENTRYPOINT `java -javaagent:/app/opentelemetry-javaagent.jar $JAVA_OPTS -jar app.jar` |
| product-service | `@opentelemetry/auto-instrumentations-node` + `@opentelemetry/api` in package.json; `CMD node --require @opentelemetry/auto-instrumentations-node/register src/server.js`; `OTEL_NODE_ENABLED_INSTRUMENTATIONS=http,express,mongodb` |
| payment-service (+ notification-worker) | `opentelemetry-distro` + OTLP exporter in requirements.txt; `opentelemetry-bootstrap -a install` adds the fastapi/pika instrumentations; `CMD opentelemetry-instrument uvicorn ...`. notification-worker's command is `opentelemetry-instrument python worker.py` with `OTEL_SERVICE_NAME=notification-worker` (compose, manifests, kustomize and helm all updated) |
| cart-service (Go) | no agent possible (one compiled binary), so code: `tracing.go` (SDK + OTLP exporter, Redis spans via `redisotel`, PING/AUTH not traced) and `main.go` (`otelhttp` wraps the server, spans named by route, `app.user_id` attribute, `trace_id` in the request log). Pinned in go.mod: otel v1.48.0, otelhttp v0.73.0, redisotel v9.24.1. Tested with a fake collector: spans join the caller's trace |

| Service | Traces | Metrics (`/metrics`) | `trace_id` in logs |
|---|---|---|---|
| gateway, user, order (Java) | Java agent in the image (done) | add `micrometer-registry-prometheus`, expose `prometheus` in actuator → `/actuator/prometheus` | Spring Boot structured logging `logging.structured.format.console: ecs` (Elastic's own format); the agent puts `trace_id`/`span_id` in the MDC, so they appear automatically |
| product (Node) | auto-instrumentations-node via `--require` (done) | `prom-client` (default + HTTP histogram) | the existing JSON `log()` helper reads the active span and adds `trace_id` (~3 lines) |
| payment + notification-worker (Python) | `opentelemetry-instrument` wrapper (done) | `prometheus-fastapi-instrumentator` | `JsonFormatter` adds the current span's `trace_id` (~3 lines) |
| cart (Go) | **by hand** (done): OTel SDK + `otelhttp` handler wrapper + `redisotel` hook, OTLP exporter, shutdown flush | `client_golang` + `promhttp` | done for the request log line (`trace_id` + `span_id`); other log lines later |
| frontend (nginx) | none at first (traces start at the gateway) | nginx exporter later, optional | – |

Things to check while doing it:
- **RabbitMQ**: one checkout = ONE trace from the gateway down to notification-worker (the Java agent
  writes `traceparent` into the message headers; Python's pika instrumentation reads it).
- `X-Request-Id` stays (people use it in support tickets); `traceparent` is what joins the spans.
- Go, Node and Python already log JSON, so only `trace_id` is added.
- Upgrading an agent = change its version (and for Java the SHA-256) in one Dockerfile line, rebuild.

### Daily routine (the docker host is recreated every day)

The nightly cleanup deletes the dev server, so the cluster and the observability stack are rebuilt each
morning. Nothing is set up by hand twice:

| Step | How | Automated by |
|---|---|---|
| host + Docker + kind/kubectl/helm + kernel settings | `infra/ec2/ec2-lab.sh` → Create docker-host | `install-docker.sh` (user-data) |
| copy `minishop/` to the host | runs after Create (or `ec2-lab.sh sync`) | `ec2-lab.sh` |
| cluster + app | `./kind.sh create`, `./kind.sh load`, `./kind.sh hdeploy` | `kind.sh` |
| observability, up to the phase reached | `./obs.sh metrics`, `./obs.sh logs`, `./obs.sh traces` (or `./obs.sh all`) | `k8s/observability/obs.sh` |

UIs are not published to the internet: open them with `kubectl port-forward` on the server plus an SSH
tunnel from the laptop (same idea as the RabbitMQ UI below).

### Day-by-day plan

| Day | Goal | Done when |
|---|---|---|
| 1 | Phase 0 + cluster metrics: `k8s/observability/` + `obs.sh`, `kube-prometheus-stack` with lab values | Grafana opens through the tunnel; node/pod dashboards show the kind cluster |
| 2 | App metrics: Micrometer, prom-client, instrumentator, client_golang; ServiceMonitors (flag in the minishop chart) | all 7 apps show as UP in Prometheus targets |
| 3 | Exporters (MySQL, Postgres, Mongo, Redis), RabbitMQ plugin; first own dashboard (request rate, errors, latency) + one alert | dashboard moves while you shop; a stopped service fires the alert |
| 4 | ECK operator, Elasticsearch (1 node), Kibana | Kibana opens; ES cluster health green/yellow |
| 5 | Logstash + Fluent Bit; Java ECS logs | every pod's logs searchable in Kibana by namespace, service, level |
| 6 | OTel Collector + Jaeger (ES storage); Java agent, Node, Python instrumentation | a checkout shows as one trace in Jaeger (gateway → order → product/payment) |
| 7 | (Go cart-service code already written) switch it on; RabbitMQ hop; `trace_id` in all logs | the trace includes cart + Redis + notification-worker; its `trace_id` finds the logs in Kibana |
| 8 | Join it up: Grafana data sources (ES, Jaeger), trace → logs links, walkthrough rehearsal | from one slow request in Grafana you reach its trace and its logs |
| 9 | Comparison: OTel Operator (+ cert-manager) injects the agent into product-service by annotation, instead of the baked-in one | same trace as before; you can explain when to pick each way |

### Day 1: metrics (run it)

`./obs.sh` alone opens a numbered menu (install / status / passwords / open a UI / remove); the commands
below are the same actions run directly.

Files: `k8s/observability/obs.sh` + `k8s/observability/metrics/kube-prometheus-stack.yaml`
(chart `kube-prometheus-stack` 96.9.0, release `kps`, namespace `monitoring`).

On the server (cluster and app already running):

```bash
dev
cd ~/minishop/k8s/observability
./obs.sh metrics          # helm install kube-prometheus-stack, ~2-3 min
./obs.sh status           # all pods Running in namespace monitoring
./obs.sh password         # URLs + the Grafana password (user admin)
```

Then browse **http://docker.konka.tech:3000** and log in as `admin` (kind maps host port 3000 to
Grafana's NodePort 30300, see "Direct access" below).

What to look at:

1. **Dashboards → Kubernetes / Compute Resources / Namespace (Pods)**, namespace `minishop`: CPU and
   memory of every MiniShop pod.
2. **Node Exporter / Nodes**: CPU, memory and disk of the EC2 host (all 3 kind nodes show the same host).
3. **Prometheus targets**: `./obs.sh ui prometheus` + laptop tunnel `ssh -N -L 9090:127.0.0.1:9090 ec2-user@docker.konka.tech`,
   then http://localhost:9090 → **Status → Targets**: everything should be **UP**.

Alertmanager the same way: `./obs.sh ui alertmanager` + tunnel port 9093 → http://localhost:9093.
To start over: `./obs.sh remove-metrics` (uninstalls the release, the namespace and the CRDs).

### Logs (run it)

Files: `k8s/observability/logs/` (ECK operator 3.6.0, Elastic Stack 9.6.0, Fluent Bit chart 0.59.1).
Tested before install: Fluent Bit `--dry-run` OK, Logstash `-t` OK, and sample Go / Java-ECS / plain-text
records through the Logstash filter gave the expected `service`, `level`, `message`, `trace_id`.

```
app stdout -> /var/log/containers/*.log -> Fluent Bit (DaemonSet) -> HTTP :8080 -> Logstash (filter)
           -> Elasticsearch data stream logs-minishop-kind -> Kibana (Discover, data view "MiniShop logs")
```

On the server:

```bash
dev
cd ~/minishop/k8s/observability
./obs.sh logs             # ~5-8 min, in order: operator, Elasticsearch, index template, Kibana, Logstash, Fluent Bit
./obs.sh status           # all pods Running; Elastic objects health green
./obs.sh password         # URLs + Kibana user elastic + password
```

Browse **https://docker.konka.tech:5601** (self-signed certificate: the browser warns once → Advanced →
Proceed), log in as `elastic`, menu → **Discover** → data view **MiniShop logs**. Click around the shop, then search:
`service : "cart-service"`, `level : "error"`, `app.status : 503`.

First install (2026-12-19) found a bug: Logstash got **HTTP 403** writing to `minishop-logs-*`, because ECK's
Logstash user may only write to Elastic's standard names (`logs-*`, `metrics-*`, `traces-*`, `logstash-*`).
Its queue filled up, so Fluent Bit got **HTTP 429**. Fix: the data stream `logs-minishop-kind`
(Elastic's `logs-<dataset>-<namespace>` naming). Also: Fluent Bit retries at most every 60 s
(`scheduler.cap`), and `obs.sh` sets Kibana's yellow system indices to 0 replicas (health green).

Not yet: Java services still print plain text (ECS JSON format comes with the trace work), so their lines
arrive with only `message` filled. To start over: `./obs.sh remove-logs`.

### Direct access (no tunnels)

| URL | What | How |
|---|---|---|
| http://docker.konka.tech:8080 | shop | kind host port 8080 → frontend hostPort 80 |
| http://docker.konka.tech:3000 | Grafana (user `admin`) | host 3000 → NodePort 30300 |
| https://docker.konka.tech:5601 | Kibana (user `elastic`) | host 5601 → NodePort 30561, https with ECK's self-signed certificate |
| http://docker.konka.tech:16686 | Jaeger (day 6) | host 16686 → NodePort 31686 (mapping already there) |

The mappings are in `k8s/kind/cluster.yaml`; kind only reads them at **create** time, so a cluster created
before 2026-12-19 needs delete + create. Passwords: `./obs.sh password`. Prometheus and Alertmanager stay
internal (`./obs.sh ui prometheus` / `alertmanager` + SSH tunnel).

⚠️ `lab.conf` has `INGRESS=all`: these ports are open to the internet. The logins have long random passwords,
Kibana's `elastic` (full admin) only travels over https. Grafana is plain http: fine for a lab that is
deleted every night; for anything longer use `INGRESS=restricted` or put TLS in front.

### Dev server capacity

The server has 15 GiB RAM; with the app running ~3.1 GiB is used (12 GiB available), no swap.

| Component | Approx RAM |
|---|---|
| Prometheus, Grafana, Alertmanager, operator, exporters | ~1.5 GB |
| Elasticsearch (1 node, 1 GB heap) | ~2 GB |
| Kibana | ~0.8 GB |
| Logstash | ~1 GB |
| Fluent Bit ×3 nodes, ECK operator | ~0.3 GB |
| OTel Collector, Jaeger | ~0.5 GB |
| OTel Java agent overhead (3 JVMs) | ~0.3 GB |
| **Total added** | **~6.5 GB → ~10 GB of 15 GB used** |

### Gotchas to remember

- **No swap**: running out of memory kills a process with no warning (usually Elasticsearch). Set
  `resources.limits` on every component.
- **Elasticsearch needs `vm.max_map_count=262144` on the EC2 host** (kind nodes share the host kernel),
  and kind + Fluent Bit need higher inotify limits. **Automated**: `infra/ec2/install-docker.sh` (the
  docker host's user-data) writes `/etc/sysctl.d/99-kind-observability.conf` on every new host.
- **Disk**: keep retention short (logs 3–7 days, metrics 7 days); check `df -h`.
- **Stop docker compose** while working on kind, so the app isn't running twice.
- **Fluent Bit → Elasticsearch 8**: `Suppress_Type_Name On` (ES 8 has no document types) and
  `Replace_Dots On` (labels like `app.kubernetes.io/name` otherwise break the ES mapping).
