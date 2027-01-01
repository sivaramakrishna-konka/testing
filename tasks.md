# tasks.md: what is going on, what to do next, how to do it

This file is the handover note for this repo. Read it when you start a new session, especially with a
**different Claude account**. Claude's memory lives in the old account and is not carried over; this
file is. Keep it current: tick boxes, add dates, move finished items to "Done log".

Last updated: 2026-12-26

---

## 0. For a new Claude session: read this first

1. Read this file, then the README of the project you're asked about (links below).
2. **How the user wants to work:**
   - **Infra and ops work** (EC2 lab, kind, kops, Terraform, scripts): do it yourself, verify it, and
     report the working result. Don't hand back "run this, then that" lists. Only hand back a step
     that really needs the user (sudo, password, console, AWS support). Still **ask before deleting**
     real resources.
   - **Learning topics** (observability, Azure, the code you wrote): explain first, in small pieces,
     before building. The user felt lost when things were built too fast. One idea at a time, with a check question.
   - Log the commands you run in `infra/ec2/commands.md` under a `## YYYY-MM-DD: topic` heading,
     each with a one-line comment. Never write secret values.
   - Keep project READMEs current when you change things.
   - Azure: teach in Azure's own terms, with **no AWS comparisons**.
   - kops for their own AWS clusters; don't push EKS (EKS is OK only for the polyglot app).
3. **Never commit secrets.** `.env`, `secrets.yaml`, `values-secrets.yaml` are mode 600 and must stay
   out of git. This repo has a GitHub remote, so keep account IDs and personal details out of
   committed files too.
4. Commit or push only when the user asks.

---

## 1. Where things are

| Path | What |
|---|---|
| `infra/ec2/` | EC2 lab: `ec2-lab.sh` (menu), `lab.conf` (settings), `install-docker.sh` (first-boot user-data), `commands.md` (command log) |
| `minishop/` | MiniShop e-commerce app (main current project). Start with `minishop/README.md` |
| `minishop/k8s/kind/` | kind cluster: `cluster.yaml`, `kind.sh` (alias `lab` on the server) |
| `minishop/k8s/{manifests,kustomize,helm}/` | Three ways to deploy the same app (keep all three, they're for learning) |
| `minishop/k8s/observability/` | `obs.sh` (menu) + metrics/ logs/ values. `learning/README.md` = hands-on study guide |
| `notes/observability/` | From-zero concept guide, 16 chapters, one a day |
| `terraform-aws/` | Terraform (modules → `kops/live` → `kops/env/<env>`); kops plan in `terraform-aws/kops/PLAN.md` |
| `azure/` | Azure learning |
| `apps/polyglot/` | Trading-simulator app: **discussion only** (NOTES.md, SCENARIOS.md, SECURITY.md) |
| `apps/task-manager/` | Older 3-tier app, deployed with GitLab CI |

---

## 2. Key facts

- AWS region **ap-south-1**. The default AWS CLI credentials are used by `ec2-lab.sh` and Terraform
  (profile `polukonda`). Key pair `konka` = `~/.ssh/id_ed25519`.
- Dev server: **docker.konka.tech**, a t3a.xlarge spot instance (4 vCPU, 15 GiB). It is
  **recreated every day** by a nightly cleanup, so everything on it must be rebuildable by script.
- `lab.conf` has `INGRESS=all`: every port is open to the internet. That includes Grafana and Kibana.
- The laptop (WSL) has no Docker, Node or Go. Code is rsynced to the server and built there.
- If AWS says `AuthFailure` or `Signature not yet current`: the WSL clock jumped. Fix it with
  `sudo hwclock -s` or `wsl --shutdown`, then retry.
- MiniShop URLs when everything is up:
  - App: http://docker.konka.tech:8080
  - Grafana: http://docker.konka.tech:3000 (user `admin`)
  - Kibana: https://docker.konka.tech:5601 (user `elastic`, self-signed certificate)
  - Jaeger (later): :16686
  - Passwords: `./obs.sh password`

---

## 3. How to do the daily routine (MiniShop on kind)

From the laptop, in `infra/ec2/`:

```bash
./ec2-lab.sh                  # menu → Create docker-host (if it already exists, Create reuses it and refreshes DNS)
./ec2-lab.sh sync             # rsync minishop/ to the server (also runs automatically after Create)
ssh ec2-user@docker.konka.tech   # alias: dev
```

On the server:

```bash
lab create                    # kind cluster "minishop" (1 control-plane + 2 workers, host ports 8080/3000/5601/16686)
lab hdeploy                   # deploy MiniShop with Helm   (or: lab deploy = plain YAML, lab kdeploy = kustomize)
lab apps                      # check the pods
cd ~/minishop/k8s/observability && ./obs.sh   # menu: 1 metrics, 2 logs, 5 status, 6 passwords, 7–10 UIs
```

`vm.max_map_count` and the inotify limits are set by `install-docker.sh` at first boot, so nothing manual is needed.

---

## 4. Open tasks

### MiniShop: observability (current focus)
Stack (decided): Prometheus + Grafana · Fluent Bit → Logstash → Elasticsearch → Kibana · OTel → Jaeger.
Kiali is deferred (it needs Istio). Day-by-day plan: `minishop/README.md` → Observability.

- [x] **Verify on a fresh server** (done 2026-12-26: Grafana 200, Kibana 200, ES green, 56k docs in logs-minishop-kind): recreate the cluster with the new `cluster.yaml` ports, then check:
  - Grafana opens on :3000 and Kibana on https :5601
  - logs arrive in the data stream `logs-minishop-kind` (Kibana → Discover, data view `logs-minishop-*`)
  - (This fixes the earlier 403/429 problem; see the README.)
- [ ] **Deep dive (teaching style)**:
  - read the built-in Grafana dashboards, PromQL basics
  - build a Grafana dashboard
  - Kibana Discover, KQL, Lens dashboards
- [ ] Day 2: `/metrics` endpoints in the apps plus ServiceMonitors (app dashboards need these)
- [ ] Java services log ECS JSON (`logging.structured.format.console: ecs`)
- [ ] Day 6: OTel Collector + Jaeger (storage = same Elasticsearch). Turn on `OTEL_SDK_DISABLED=false`.
  `obs.sh traces` is a stub now.
- [ ] Save dashboards to git (Grafana JSON, Kibana ndjson)
- [ ] An alert for "no new logs"; make `obs.sh` check that documents are arriving
- [ ] A load generator, so the dashboards have traffic
- [ ] Day 9: compare with the OTel Operator (on product-service)
- [ ] Walk the user through the code that was written (Dockerfiles with OTel, `cart-service/tracing.go`,
  `obs.sh`, values files), one file at a time

### Learning (user reads, Claude answers questions)
- [ ] `notes/observability/` chapters 01–16 (one a day)
- [ ] `minishop/k8s/observability/learning/README.md` modules (tick boxes there)

### Azure
- [ ] Lesson 1 (Cost Management + resource groups) sent; waiting for the user's results.
  Still to find out: is the subscription "practice" a free trial or pay-as-you-go?
- Order: resource groups/cost → VNet/NSG → VM → ACR → Storage → managed DBs → Key Vault + Managed
  Identity → Container Apps → AKS → Azure Monitor → Entra ID/RBAC → IaC → MiniShop on Azure.
  Each concept comes with a small demo app.

### kops (terraform-aws/kops)
- [ ] Recreate dev cluster `kops-cluster.konka.tech` with `kr dev create` (the hand-built one is to be deleted)
- [ ] AWS support case: the account can't create NLBs. Use ALB through the AWS Load Balancer Controller for Ingress.
- Plan and build order: `terraform-aws/kops/PLAN.md`

### Other / later
- [ ] Task Manager: redeploy after a lab Create (menu option or auto-trigger the pipelines)
- [ ] Polyglot trading app: still in discussion. **Don't design or code** until the user says so.
- [ ] Personal site konka.tech on S3 + CloudFront (ACM certificate in us-east-1)

---

## 5. Done log (newest first)

- 2026-12-26: direct access verified (Grafana :3000, Kibana :5601); logs pipeline working end to end
- 2026-12-26: `notes/observability/` concept guide (16 chapters); this tasks.md
- 2026-12-24: kops dev values extended (DNS zone, api mode, etcd sizes)
- 2026-12-19: observability decided; OTel baked into all images (off by default); Go manual tracing;
  metrics installed (kube-prometheus-stack 96.9.0); logs stack written and installed, then the 403 fix
  (data stream); obs.sh menu; direct access ports; kernel tuning in install-docker.sh; learning guide
- 2026-12-15 to 18: MiniShop built and running on compose, kind (manifests / kustomize / helm); `ec2-lab.sh sync`
