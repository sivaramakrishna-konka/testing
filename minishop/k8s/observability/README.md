# MiniShop observability (kind lab)

The whole plan, decisions and day-by-day steps are in [../../README.md](../../README.md), section
"Observability". **Study guide** (concepts, flows, PromQL/KQL, dashboards, troubleshooting, drills, RCA):
[learning/README.md](learning/README.md). This folder holds what gets installed, one folder per phase:

```
observability/
├── obs.sh                              installs / checks / opens each phase (run on the dev server)
├── metrics/kube-prometheus-stack.yaml  Prometheus + Grafana + Alertmanager values (kind-sized)
├── logs/
│   ├── eck-operator.yaml               ECK operator values (runs Elasticsearch/Kibana/Logstash for us)
│   ├── elasticsearch.yaml              Elasticsearch 9.6.0, 1 node, 1g heap, 5Gi volume
│   ├── index-template.json             data stream logs-minishop-*: 0 replicas + field types (loaded by obs.sh)
│   ├── kibana.yaml                     Kibana 9.6.0 (plain http, reached by port-forward only)
│   ├── logstash.yaml                   Logstash 9.6.0 + the pipeline: http input -> filter -> Elasticsearch
│   └── fluent-bit.yaml                 Fluent Bit DaemonSet values: tail container logs -> Logstash
└── (traces/ comes on day 6)
```

## Menu

`./obs.sh` with no arguments opens a numbered menu (like `ec2-lab.sh`); it stays open until `q`:

```
Observability | cluster kind-minishop
  metrics: installed    logs: not installed
  Install:  1) metrics    2) logs        3) traces (day 6)   4) all
  Check:    5) status     6) passwords
  Open UI:  7) grafana    8) prometheus  9) alertmanager    10) kibana   (Ctrl+C = back to menu)
  Remove:  11) metrics   12) logs
  q) quit
```

Every action also works directly, e.g. `./obs.sh logs`, `./obs.sh ui prometheus` (`./obs.sh --help` lists them).

## Every morning (the server is new each day)

```bash
dev
cd ~/minishop/k8s/kind && ./kind.sh create && ./kind.sh load && ./kind.sh hdeploy
cd ~/minishop/k8s/observability && ./obs.sh all      # or ./obs.sh -> 4
```

## Logs: how a log line travels

```
app prints to stdout
  -> containerd writes /var/log/containers/<pod>_<namespace>_<container>-<id>.log   (on the node)
  -> Fluent Bit (DaemonSet, one per node): tail the file, add namespace/pod/container
  -> HTTP POST to Logstash :8080 (Service minishop-ls-http)
  -> Logstash filter: parse the app's JSON into "app", fill message / level / service / trace_id
  -> Elasticsearch data stream logs-minishop-kind (HTTPS, user made by ECK; it may only write logs-*, metrics-*, ...)
  -> Kibana: Discover -> data view "MiniShop logs"
```

```bash
./obs.sh logs             # ~5-8 min: operator, Elasticsearch, template, Kibana, Logstash, Fluent Bit, data view
./obs.sh status           # pods + "Elastic objects" health (green)
./obs.sh password         # URLs + Kibana user elastic + password -> https://docker.konka.tech:5601
./obs.sh remove-logs      # remove everything (asks first)
```

In Kibana: menu -> **Discover** -> data view **MiniShop logs**. Try these searches (KQL):
`service : "cart-service"`, `level : "error"`, `kubernetes.namespace_name : "minishop"`,
`app.status : 503`, `trace_id : "<id>"`.

## Day 1: metrics

```bash
./obs.sh metrics          # helm install kube-prometheus-stack (~2-3 min)
./obs.sh status           # pods in namespace monitoring + memory
./obs.sh password         # URLs + Grafana admin password
```

| UI | How to open |
|---|---|
| Grafana | **http://docker.konka.tech:3000** directly (kind: host 3000 → NodePort 30300) |
| Kibana | **https://docker.konka.tech:5601** directly (host 5601 → NodePort 30561; self-signed cert warning once) |
| Prometheus | `./obs.sh ui prometheus` + laptop `ssh -N -L 9090:127.0.0.1:9090 ec2-user@docker.konka.tech` → http://localhost:9090 (Status → Targets) |
| Alertmanager | `./obs.sh ui alertmanager` + laptop `ssh -N -L 9093:127.0.0.1:9093 ec2-user@docker.konka.tech` → http://localhost:9093 |

Grafana/Kibana: the port mappings are in `../kind/cluster.yaml` (read only when the cluster is created).
⚠️ With `INGRESS=all` in lab.conf they are open to the internet; Prometheus/Alertmanager stay internal.

What to look at in Grafana (user `admin`):

1. **Dashboards → Kubernetes / Compute Resources / Namespace (Pods)**, namespace `minishop`: CPU and memory per pod.
2. **Node Exporter / Nodes**: the EC2 host's CPU, memory and disk.
3. In Prometheus, **Status → Targets**: everything **UP**.

kind notes: controller-manager, scheduler, etcd and kube-proxy are not scraped (they listen on
127.0.0.1 inside the node container); the three node-exporters all see the same EC2 host.
