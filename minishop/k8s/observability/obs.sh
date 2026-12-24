#!/usr/bin/env bash
#------------------------------------------------------------------------------#
# Observability stack for MiniShop on the kind cluster. Run it ON the dev server,
# after the cluster exists (../kind/kind.sh create):
#
#   dev                                  # ssh to the dev server
#   cd ~/minishop/k8s/observability
#   ./obs.sh                             # numbered menu (stays open until q)
#   ./obs.sh <action>                    # or run one action directly
#
# The server is deleted every night, so this script rebuilds the stack each morning.
# One action per phase; run them in order as the phases get done:
#
#   metrics          Prometheus, Grafana, Alertmanager, kube-state-metrics, node-exporter
#                    (helm chart kube-prometheus-stack, release kps, namespace monitoring)
#   logs             ECK operator, Elasticsearch, Kibana, Logstash, Fluent Bit
#                    (namespaces elastic-system + logging)
#   traces           (day 6)   OTel Collector, Jaeger
#   all              every phase that exists so far, in order
#
#   status           pods, services and memory of every observability namespace
#   password         Grafana's and Elasticsearch/Kibana's admin passwords (generated, never in files)
#   ui <name>        grafana | kibana: print the direct URL (docker.konka.tech:3000 / :5601)
#                    prometheus | alertmanager: port-forward + the laptop SSH tunnel to use
#   remove-metrics   uninstall the metrics stack (helm uninstall + namespace + CRDs)
#   remove-logs      uninstall the logging stack (everything in logging + the ECK operator + its CRDs)
#
# Versions: pinned below; override with env vars, e.g. KPS_VERSION=96.9.0 ./obs.sh metrics
# (the Elastic Stack version 9.6.0 is in logs/elasticsearch.yaml, kibana.yaml, logstash.yaml)
#------------------------------------------------------------------------------#
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTEXT="${CONTEXT:-kind-minishop}"
PUBLIC_HOST="${PUBLIC_HOST:-docker.konka.tech}"   # DNS name of the dev server (kind maps 3000/5601 there)

# ---- metrics ----
KPS_CHART=oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack
KPS_VERSION="${KPS_VERSION:-96.9.0}"
KPS_RELEASE=kps
KPS_NS=monitoring

# ---- logs ----
ECK_VERSION="${ECK_VERSION:-3.6.0}"          # helm chart elastic/eck-operator
FLUENTBIT_VERSION="${FLUENTBIT_VERSION:-0.59.1}"  # helm chart fluent/fluent-bit (Fluent Bit 5.2.2)
LOG_NS=logging
ECK_NS=elastic-system

die()  { echo "❌ $*" >&2; exit 1; }
step() { echo; echo "▶ $*"; }
k()    { kubectl --context "$CONTEXT" "$@"; }
h()    { helm --kube-context "$CONTEXT" "$@"; }

need_cluster() {
  for c in kubectl helm; do command -v "$c" >/dev/null || die "$c not found: run this on the dev server"; done
  k get nodes >/dev/null 2>&1 || die "no cluster at context $CONTEXT. Create it first: ../kind/kind.sh create"
}

#---------------------------------- metrics -----------------------------------#
do_metrics() {
  need_cluster
  step "kube-prometheus-stack $KPS_VERSION -> namespace $KPS_NS (release $KPS_RELEASE)"
  # upgrade --install: installs the first time, applies changed values on later runs.
  # The chart also installs the operator's CRDs (ServiceMonitor, PrometheusRule, ...).
  h upgrade --install "$KPS_RELEASE" "$KPS_CHART" --version "$KPS_VERSION" \
    --namespace "$KPS_NS" --create-namespace \
    -f "$DIR/metrics/kube-prometheus-stack.yaml" \
    --wait --timeout 10m

  step "Waiting for Prometheus and Alertmanager (started by the operator after helm finishes)"
  k -n "$KPS_NS" rollout status statefulset/prometheus-kps-prometheus --timeout=5m
  k -n "$KPS_NS" rollout status statefulset/alertmanager-kps-alertmanager --timeout=5m

  k -n "$KPS_NS" get pods
  echo
  echo "✅ Metrics stack is up. Grafana: http://$PUBLIC_HOST:3000   (user admin, password: ./obs.sh password)"
}

do_remove_metrics() {
  need_cluster
  read -r -p "Remove the metrics stack (release $KPS_RELEASE, namespace $KPS_NS, its CRDs)? Type yes: " a
  [[ $a == yes ]] || die "cancelled"
  step "helm uninstall $KPS_RELEASE"
  h uninstall "$KPS_RELEASE" -n "$KPS_NS" --wait || true
  k delete namespace "$KPS_NS" --ignore-not-found
  # helm never deletes CRDs it installed; do it so a later install starts clean
  step "Deleting the Prometheus Operator CRDs (*.monitoring.coreos.com)"
  k get crd -o name | grep 'monitoring.coreos.com' | xargs -r kubectl --context "$CONTEXT" delete
  echo "✅ Metrics stack removed."
}

#----------------------------------- logs -------------------------------------#
# es_api <METHOD> <path> [file]: call Elasticsearch's REST API as user "elastic", through a short
# port-forward on the server's localhost (TLS: ECK's self-signed cert, so -k).
# The background port-forwards call kubectl directly (not k): then $! is kubectl's own PID and
# "kill $pf" really stops it.
es_api() {
  local method=$1 path=$2 file=${3:-} pw pf rc=0
  pw=$(k -n "$LOG_NS" get secret minishop-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d)
  kubectl --context "$CONTEXT" -n "$LOG_NS" port-forward svc/minishop-es-http 19200:9200 >/dev/null 2>&1 & pf=$!
  sleep 3
  if [[ -n $file ]]; then
    curl -sk -u "elastic:$pw" -X "$method" "https://127.0.0.1:19200$path" \
      -H 'Content-Type: application/json' --data-binary "@$file" || rc=$?
  else
    curl -sk -u "elastic:$pw" -X "$method" "https://127.0.0.1:19200$path" || rc=$?
  fi
  echo
  kill "$pf" 2>/dev/null || true
  return $rc
}

# es_fix_replicas: a single node can't hold replica copies, so any index asking for one stays
# "yellow". Set those to 0 replicas (Kibana creates a few such system indices).
es_fix_replicas() {
  local pw pf idx
  pw=$(k -n "$LOG_NS" get secret minishop-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d)
  kubectl --context "$CONTEXT" -n "$LOG_NS" port-forward svc/minishop-es-http 19200:9200 >/dev/null 2>&1 & pf=$!
  sleep 3
  for idx in $(curl -sk -u "elastic:$pw" "https://127.0.0.1:19200/_cat/indices?h=index&health=yellow&expand_wildcards=all"); do
    echo "  $idx -> 0 replicas"
    curl -sk -u "elastic:$pw" -X PUT "https://127.0.0.1:19200/$idx/_settings" \
      -H 'Content-Type: application/json' -d '{"index":{"number_of_replicas":0}}' >/dev/null || true
  done
  kill "$pf" 2>/dev/null || true
}

# kibana_api <METHOD> <path> <json>: same idea for Kibana's API (https, self-signed cert: -k)
kibana_api() {
  local method=$1 path=$2 body=$3 pw pf rc=0
  pw=$(k -n "$LOG_NS" get secret minishop-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d)
  kubectl --context "$CONTEXT" -n "$LOG_NS" port-forward svc/minishop-kb-http 15601:5601 >/dev/null 2>&1 & pf=$!
  sleep 3
  curl -sk -u "elastic:$pw" -X "$method" "https://127.0.0.1:15601$path" \
    -H 'kbn-xsrf: obs.sh' -H 'Content-Type: application/json' -d "$body" || rc=$?
  echo
  kill "$pf" 2>/dev/null || true
  return $rc
}

do_logs() {
  need_cluster
  step "Helm repos elastic + fluent"
  helm repo add elastic https://helm.elastic.co >/dev/null 2>&1 || true
  helm repo add fluent https://fluent.github.io/helm-charts >/dev/null 2>&1 || true
  helm repo update elastic fluent >/dev/null

  step "1/6 ECK operator $ECK_VERSION -> namespace $ECK_NS (also installs the Elasticsearch/Kibana/Logstash CRDs)"
  k create namespace "$LOG_NS" --dry-run=client -o yaml | k apply -f - >/dev/null
  h upgrade --install elastic-operator elastic/eck-operator --version "$ECK_VERSION" \
    --namespace "$ECK_NS" --create-namespace -f "$DIR/logs/eck-operator.yaml" --wait --timeout 5m

  step "2/6 Elasticsearch (1 node) -> namespace $LOG_NS. First start takes 1-3 minutes"
  k apply -f "$DIR/logs/elasticsearch.yaml"
  # the operator creates the pod a few seconds after the apply; wait until it reports health green
  k -n "$LOG_NS" wait elasticsearch/minishop --for=jsonpath='{.status.health}'=green --timeout=10m

  step "3/6 Index template minishop-logs for data stream logs-minishop-* (0 replicas, field types)"
  es_api PUT /_index_template/minishop-logs "$DIR/logs/index-template.json"

  step "4/6 Kibana"
  k apply -f "$DIR/logs/kibana.yaml"
  k -n "$LOG_NS" wait kibana/minishop --for=jsonpath='{.status.health}'=green --timeout=10m

  step "5/6 Logstash"
  k apply -f "$DIR/logs/logstash.yaml"
  # the StatefulSet appears a few seconds after the apply
  until k -n "$LOG_NS" get statefulset minishop-ls >/dev/null 2>&1; do sleep 3; done
  k -n "$LOG_NS" rollout status statefulset/minishop-ls --timeout=10m

  step "6/6 Fluent Bit $FLUENTBIT_VERSION (DaemonSet: one pod per node)"
  h upgrade --install fluent-bit fluent/fluent-bit --version "$FLUENTBIT_VERSION" \
    --namespace "$LOG_NS" -f "$DIR/logs/fluent-bit.yaml" --wait --timeout 5m

  step "Kibana data view 'MiniShop logs' (logs-minishop-*), so Discover works right away"
  kibana_api POST /api/data_views/data_view \
    '{"override":true,"data_view":{"id":"minishop-logs","title":"logs-minishop-*","name":"MiniShop logs","timeFieldName":"@timestamp"}}' >/dev/null

  step "Single node: indices that ask for a replica copy (Kibana's own) -> 0 replicas, so health is green"
  es_fix_replicas

  k -n "$LOG_NS" get pods
  echo
  echo "✅ Logging stack is up. In ~30s the first logs are in Elasticsearch:"
  echo "   https://$PUBLIC_HOST:5601   (user elastic, password: ./obs.sh password) -> Discover -> MiniShop logs"
  echo "   (self-signed certificate: the browser warns once, choose Advanced -> Proceed)"
}

do_remove_logs() {
  need_cluster
  read -r -p "Remove the logging stack (namespace $LOG_NS with all logs, ECK operator, its CRDs)? Type yes: " a
  [[ $a == yes ]] || die "cancelled"
  h uninstall fluent-bit -n "$LOG_NS" --wait 2>/dev/null || true
  # delete the Elastic objects first, so the operator removes their pods/volumes cleanly
  k -n "$LOG_NS" delete logstash,kibana,elasticsearch --all --ignore-not-found --wait
  k delete namespace "$LOG_NS" --ignore-not-found
  h uninstall elastic-operator -n "$ECK_NS" --wait 2>/dev/null || true
  k delete namespace "$ECK_NS" --ignore-not-found
  step "Deleting the ECK CRDs (*.k8s.elastic.co)"
  k get crd -o name | grep 'k8s.elastic.co' | xargs -r kubectl --context "$CONTEXT" delete
  echo "✅ Logging stack removed."
}

#----------------------------------- later ------------------------------------#
do_traces() { echo "ℹ️  traces: not built yet (day 6 of the plan, see ../../README.md)"; }

do_all() {
  do_metrics
  do_logs
  # do_traces joins here when it exists
}

#---------------------------------- helpers -----------------------------------#
do_status() {
  need_cluster
  local ns
  for ns in "$KPS_NS" "$ECK_NS" "$LOG_NS"; do
    k get namespace "$ns" >/dev/null 2>&1 || { echo "(namespace $ns: not installed)"; continue; }
    step "Namespace $ns: pods"
    k -n "$ns" get pods -o wide
    step "Namespace $ns: services"
    k -n "$ns" get svc
  done
  if k get namespace "$LOG_NS" >/dev/null 2>&1; then
    step "Elastic objects (health as reported by the ECK operator)"
    k -n "$LOG_NS" get elasticsearch,kibana,logstash 2>/dev/null || true
  fi
  step "Memory of the kind nodes (each node is one Docker container)"
  docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}' \
    $(docker ps -q --filter label=io.x-k8s.kind.cluster) 2>/dev/null || true
  step "EC2 host memory"
  free -h
}

do_password() {
  need_cluster
  echo "Shop     http://$PUBLIC_HOST:8080"
  echo "Grafana  http://$PUBLIC_HOST:3000"
  echo "Kibana   https://$PUBLIC_HOST:5601   (self-signed certificate: Advanced -> Proceed)"
  echo
  if k -n "$KPS_NS" get secret kps-grafana >/dev/null 2>&1; then
    echo -n "Grafana                 user admin    password: "
    k -n "$KPS_NS" get secret kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d
    echo
  fi
  if k -n "$LOG_NS" get secret minishop-es-elastic-user >/dev/null 2>&1; then
    echo -n "Kibana / Elasticsearch  user elastic  password: "
    k -n "$LOG_NS" get secret minishop-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d
    echo
  fi
}

# ui <name>: port-forward on the server's localhost (never open to the internet) + print the tunnel
do_ui() {
  need_cluster
  local name="${1:-}" svc port target ns="$KPS_NS"
  case "$name" in
    grafana)      svc=kps-grafana;      port=3000; target=80 ;;
    prometheus)   svc=kps-prometheus;   port=9090; target=9090 ;;
    alertmanager) svc=kps-alertmanager; port=9093; target=9093 ;;
    kibana)       : ;;
    *) die "usage: ./obs.sh ui grafana|prometheus|alertmanager|kibana" ;;
  esac
  # Grafana and Kibana are reachable directly (kind maps host ports 3000 / 5601 to their NodePorts),
  # so no port-forward: those host ports belong to kind now.
  case "$name" in
    grafana) echo "Grafana: http://$PUBLIC_HOST:3000   (user admin, password: ./obs.sh password)"; return 0 ;;
    kibana)  echo "Kibana:  https://$PUBLIC_HOST:5601  (user elastic, password: ./obs.sh password)"
             echo "         self-signed certificate: the browser warns once -> Advanced -> Proceed"; return 0 ;;
  esac
  echo "On the LAPTOP, in another terminal:"
  echo "   ssh -N -L $port:127.0.0.1:$port ec2-user@docker.konka.tech"
  echo "then browse http://localhost:$port"
  echo
  echo "Forwarding 127.0.0.1:$port -> svc/$svc:$target (Ctrl+C to stop)"
  k -n "$ns" port-forward --address 127.0.0.1 "svc/$svc" "$port:$target"
}

#------------------------------------ menu ------------------------------------#
# installed <ns> <release>: "installed" / "not installed", for the menu header
installed() { h status "$2" -n "$1" >/dev/null 2>&1 && echo "installed" || echo "not installed"; }

# run_step <function> [args]: run one action in a subshell, so an error (die / set -e) brings you
# back to the menu instead of closing the script
run_step() { ( "$@" ) || echo "⚠️  '$*' stopped with an error (see above). Back to the menu."; }

# open_ui <name>: Ctrl+C stops the port-forward only, then the menu comes back
open_ui() {
  trap 'echo' INT                 # the menu survives Ctrl+C; kubectl (the child) still stops
  run_step do_ui "$1"
  trap - INT
}

menu() {
  need_cluster
  local c
  while true; do
    echo
    echo "Observability | cluster $CONTEXT"
    echo "  metrics: $(installed "$KPS_NS" "$KPS_RELEASE")    logs: $(installed "$LOG_NS" fluent-bit)"
    echo "  Grafana http://$PUBLIC_HOST:3000   Kibana https://$PUBLIC_HOST:5601   (6 = passwords)"
    echo "  Install:  1) metrics    2) logs        3) traces (day 6)   4) all"
    echo "  Check:    5) status     6) passwords"
    echo "  Open UI:  7) grafana    8) prometheus  9) alertmanager    10) kibana   (8/9: Ctrl+C = back to menu)"
    echo "  Remove:  11) metrics   12) logs"
    echo "  q) quit"
    read -rp "Choose: " c || exit 0
    case "${c,,}" in
      1)  run_step do_metrics ;;
      2)  run_step do_logs ;;
      3)  run_step do_traces ;;
      4)  run_step do_all ;;
      5)  run_step do_status ;;
      6)  run_step do_password ;;
      7)  open_ui grafana ;;
      8)  open_ui prometheus ;;
      9)  open_ui alertmanager ;;
      10) open_ui kibana ;;
      11) run_step do_remove_metrics ;;
      12) run_step do_remove_logs ;;
      q|quit|exit) exit 0 ;;
      *)  echo "Unknown choice '$c'" ;;
    esac
  done
}

#------------------------------------ main ------------------------------------#
[[ $# -eq 0 ]] && menu

case "${1:-}" in
  metrics)        do_metrics ;;
  logs)           do_logs ;;
  traces)         do_traces ;;
  all)            do_all ;;
  status)         do_status ;;
  password)       do_password ;;
  ui)             do_ui "${2:-}" ;;
  remove-metrics) do_remove_metrics ;;
  remove-logs)    do_remove_logs ;;
  -h|--help) sed -n '3,28p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown action '$1' (metrics | logs | traces | all | status | password | ui <name> | remove-metrics | remove-logs), or run ./obs.sh for the menu" ;;
esac
