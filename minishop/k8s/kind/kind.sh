#!/usr/bin/env bash
#------------------------------------------------------------------------------#
# kind cluster runner for MiniShop. Run it ON the dev server (kind needs Docker):
#
#   dev                              # ssh to the dev server
#   cd ~/minishop/k8s/kind
#   ./kind.sh                        # menu (stays open after each action, q = quit)
#   ./kind.sh <action>
#
# Cluster:
#   install   download kind + kubectl into /usr/local/bin (checksums verified)
#   create    create the cluster from cluster.yaml, wait until all nodes are Ready
#   status    nodes, system pods, node containers and their memory use
#   delete    delete the cluster (type its name to confirm). Images and volumes of
#             the docker compose MiniShop are not touched.
# MiniShop in the cluster:
#   load      build the images (docker compose build) and copy them into the kind nodes
#   deploy    plain YAML:  kubectl apply -f ../manifests -R (namespace first) + wait until ready
#   kdeploy   kustomize:   kubectl apply -k ../kustomize/overlays/kind          + wait until ready
#   hdeploy   helm:        helm upgrade --install minishop ../helm/minishop          + wait until ready
#             (same objects every way: pick one; ./kind.sh undeploy before switching)
#   apps      pods, services, volumes in namespace minishop
#   undeploy  delete namespace minishop: all pods AND the database volumes
#
# Versions: override with env vars, e.g. KIND_VERSION=v0.33.0 KUBECTL_VERSION=v1.37.4 ./kind.sh install
#------------------------------------------------------------------------------#
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$DIR/cluster.yaml"
CLUSTER="$(awk '/^name:/ {print $2; exit}' "$CONFIG")"
CONTEXT="kind-$CLUSTER"
APP_ROOT="$(cd "$DIR/../.." && pwd)"           # minishop/ (docker-compose.yml, k8s/manifests)
NS=minishop
# Images built by docker compose; notification-worker runs the payment-service image
IMAGES=(frontend gateway user-service product-service cart-service order-service payment-service)

KIND_VERSION="${KIND_VERSION:-v0.33.0}"
KUBECTL_VERSION="${KUBECTL_VERSION:-v1.37.4}"

die()  { echo "❌ $*" >&2; exit 1; }
step() { echo; echo "▶ $*"; }

arch() {
  case "$(uname -m)" in
    x86_64) echo amd64 ;;
    aarch64 | arm64) echo arm64 ;;
    *) die "unsupported CPU $(uname -m)" ;;
  esac
}

cluster_exists() { command -v kind >/dev/null && kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; }

need_tools() {
  command -v docker >/dev/null || die "docker not found: run this on the dev server"
  docker info >/dev/null 2>&1 || die "cannot talk to Docker (is your user in the docker group?)"
  for c in kind kubectl; do command -v "$c" >/dev/null || die "$c not installed. Run: ./kind.sh install"; done
}

#--------------------------------- install ------------------------------------#
# download <url> <dest>: fetch a binary and its published sha256, verify, install
download() {
  local url="$1" dest="$2" tmp sum
  tmp="$(mktemp)"
  curl -fsSL -o "$tmp" "$url" || { rm -f "$tmp"; die "download failed: $url"; }
  sum="$(curl -fsSL "$3" | awk '{print $1}')" || { rm -f "$tmp"; die "checksum download failed: $3"; }
  echo "$sum  $tmp" | sha256sum -c --quiet - || { rm -f "$tmp"; die "checksum mismatch for $url"; }
  sudo install -m 0755 "$tmp" "$dest"
  rm -f "$tmp"
  echo "  installed $dest"
}

do_install() {
  local a; a="$(arch)"
  step "kind $KIND_VERSION"
  download "https://kind.sigs.k8s.io/dl/$KIND_VERSION/kind-linux-$a" /usr/local/bin/kind \
           "https://kind.sigs.k8s.io/dl/$KIND_VERSION/kind-linux-$a.sha256sum"
  step "kubectl $KUBECTL_VERSION"
  download "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$a/kubectl" /usr/local/bin/kubectl \
           "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$a/kubectl.sha256"
  echo
  kind version
  kubectl version --client | head -1
  echo "✅ Tools installed. Next: ./kind.sh create"
}

#---------------------------------- create ------------------------------------#
do_create() {
  need_tools
  cluster_exists && die "cluster '$CLUSTER' already exists (./kind.sh status, or delete it first)"
  for p in 8080 8443 6443 3000 5601 16686; do
    if sudo ss -tlnH "sport = :$p" | grep -q .; then die "host port $p is already in use (see cluster.yaml)"; fi
  done

  step "kind create cluster ($CLUSTER: 1 control-plane + 2 workers)"
  # --wait: kind waits until the control plane is Ready before returning
  kind create cluster --config "$CONFIG" --wait 5m

  step "Waiting for all nodes to be Ready"
  kubectl --context "$CONTEXT" wait --for=condition=Ready nodes --all --timeout=180s

  do_status
  echo
  echo "✅ Cluster '$CLUSTER' is up. kubectl now points at it (context $CONTEXT):"
  echo "   kubectl get nodes"
}

#---------------------------------- status ------------------------------------#
do_status() {
  need_tools
  if ! cluster_exists; then echo "No cluster named '$CLUSTER'. Create it: ./kind.sh create"; return 0; fi
  step "Nodes"
  kubectl --context "$CONTEXT" get nodes -o wide
  step "System pods"
  kubectl --context "$CONTEXT" get pods -A
  step "Node containers (each Kubernetes node is one Docker container)"
  docker ps --filter "label=io.x-k8s.kind.cluster=$CLUSTER" \
    --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
  step "Memory used by the nodes"
  docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}' \
    $(docker ps -q --filter "label=io.x-k8s.kind.cluster=$CLUSTER")
}

#---------------------------------- delete ------------------------------------#
do_delete() {
  need_tools
  cluster_exists || die "no cluster named '$CLUSTER'"
  echo
  echo "  This DELETES the kind cluster '$CLUSTER': its node containers and everything deployed in it."
  echo "  The docker compose MiniShop on port 80 is not affected."
  read -rp "  Type '$CLUSTER' to confirm: " ans
  [[ "$ans" == "$CLUSTER" ]] || die "Cancelled."
  step "kind delete cluster --name $CLUSTER"
  kind delete cluster --name "$CLUSTER"
  echo "✅ Deleted."
}

#----------------------------------- load -------------------------------------#
# Pods in kind can't see the server's Docker images: each node has its own containerd.
# kind load copies an image into every node, so imagePullPolicy IfNotPresent finds it.
do_load() {
  need_tools
  cluster_exists || die "no cluster named '$CLUSTER' (./kind.sh create)"
  step "Building images (docker compose build in $APP_ROOT)"
  (cd "$APP_ROOT" && docker compose build "${IMAGES[@]}")
  local img
  for img in "${IMAGES[@]}"; do
    step "kind load docker-image minishop-$img:latest"
    kind load docker-image "minishop-$img:latest" --name "$CLUSTER"
  done
  echo "✅ Images loaded. Next: ./kind.sh deploy"
}

#---------------------------------- deploy ------------------------------------#
do_deploy() {
  local mode="${1:-plain}"
  need_tools
  cluster_exists || die "no cluster named '$CLUSTER' (./kind.sh create)"
  local k=(kubectl --context "$CONTEXT")
  if [[ "$mode" == helm ]]; then
    command -v helm >/dev/null || die "helm not installed (install-docker.sh K8S_TOOLS=true installs it)"
    local h="$APP_ROOT/k8s/helm"
    [[ -f "$h/values-secrets.yaml" ]] || die "$h/values-secrets.yaml not found (passwords)"
    # Helm only manages objects it created: refuse if MiniShop was deployed with deploy/kdeploy.
    if ! helm --kube-context "$CONTEXT" -n "$NS" status minishop >/dev/null 2>&1 \
       && [[ -n "$("${k[@]}" -n "$NS" get deployment -o name 2>/dev/null)" ]]; then
      die "MiniShop is already deployed without Helm in '$NS'. Run ./kind.sh undeploy first."
    fi
    # upgrade --install = install the first time, upgrade after. Later -f files override earlier ones.
    step "helm upgrade --install minishop k8s/helm/minishop -f values-kind.yaml -f values-secrets.yaml"
    helm --kube-context "$CONTEXT" upgrade --install minishop "$h/minishop" \
      -n "$NS" --create-namespace -f "$h/values-kind.yaml" -f "$h/values-secrets.yaml"
  elif [[ "$mode" == kustomize ]]; then
    # kustomize puts the namespace first by itself and appends a content hash to each generated
    # ConfigMap/Secret name: changing config.env/secrets.env restarts exactly the pods that use it.
    step "kubectl apply -k k8s/kustomize/overlays/kind"
    "${k[@]}" apply -k "$APP_ROOT/k8s/kustomize/overlays/kind"
  else
    local m="$APP_ROOT/k8s/manifests"
    # Every folder has the same namespace.yaml. Apply it first: inside a folder "config.yaml" sorts
    # before "namespace.yaml", and a ConfigMap can't be created in a namespace that doesn't exist yet.
    step "Namespace $NS"
    "${k[@]}" apply -f "$m/frontend/namespace.yaml"

    step "kubectl apply -f k8s/manifests -R   (one folder per service: config, secrets, workload, service)"
    "${k[@]}" apply -f "$m" -R
  fi

  local r
  step "Waiting for the data stores"
  for r in $("${k[@]}" -n "$NS" get statefulset -o name); do
    "${k[@]}" -n "$NS" rollout status "$r" --timeout=300s
  done
  step "Waiting for the services (the Java ones take 1-2 minutes)"
  for r in $("${k[@]}" -n "$NS" get deployment -o name); do
    "${k[@]}" -n "$NS" rollout status "$r" --timeout=600s
  done

  do_apps
  echo
  echo "✅ MiniShop is running in kind: http://$(curl -fsS --max-time 3 https://checkip.amazonaws.com 2>/dev/null || echo '<server>'):8080"
}

do_apps() {
  need_tools
  local k=(kubectl --context "$CONTEXT" -n "$NS")
  step "Pods (NODE column: which kind node runs each pod)"
  "${k[@]}" get pods -o wide
  step "Services"
  "${k[@]}" get svc
  step "Volumes (one PersistentVolumeClaim per database)"
  "${k[@]}" get pvc
}

do_undeploy() {
  need_tools
  echo
  echo "  This deletes namespace '$NS' in kind: every MiniShop pod AND the database volumes"
  echo "  (users, orders, carts in the cluster). The cluster itself and docker compose are not touched."
  read -rp "  Type '$NS' to confirm: " ans
  [[ "$ans" == "$NS" ]] || die "Cancelled."
  kubectl --context "$CONTEXT" delete namespace "$NS" --wait=true
  echo "✅ Undeployed."
}

#----------------------------------- main -------------------------------------#
run_action() {
  case "$1" in
    install) do_install ;;
    create)  do_create ;;
    status)  do_status ;;
    delete)  do_delete ;;
    load)    do_load ;;
    deploy)  do_deploy plain ;;
    kdeploy) do_deploy kustomize ;;
    hdeploy) do_deploy helm ;;
    apps)    do_apps ;;
    undeploy) do_undeploy ;;
    -h | --help) awk 'NR > 2 && /^#---/ {exit} NR > 2 {sub(/^# ?/, ""); print}' "$0" ;;
    *) die "unknown action '$1' (install | create | status | delete | load | deploy | kdeploy | hdeploy | apps | undeploy)" ;;
  esac
}

# Menu: stays open after each action (like ec2-lab.sh) until you choose q.
# Each action runs in a subshell ( ... ): a failure (die = exit 1) ends only that action,
# prints its error, and brings you back to the menu instead of closing the script.
menu() {
  local c action
  while true; do
    echo
    echo "kind cluster '$CLUSTER' | context $CONTEXT | namespace $NS"
    echo "  cluster:  1) install   2) create   3) status   4) delete"
    echo "  minishop: 5) load      6) deploy (plain YAML)   7) kdeploy (kustomize)   8) hdeploy (helm)"
    echo "            9) apps     10) undeploy     q) quit"
    read -rp "Choose: " c || { echo; exit 0; }        # Ctrl+D = quit
    case "$c" in
      1) action=install ;; 2) action=create ;; 3) action=status ;; 4) action=delete ;;
      5) action=load ;; 6) action=deploy ;; 7) action=kdeploy ;; 8) action=hdeploy ;;
      9) action=apps ;; 10) action=undeploy ;;
      q | Q | quit | exit) exit 0 ;;
      "") continue ;;
      *) echo "❌ unknown choice '$c'"; continue ;;
    esac
    ( run_action "$action" ) || echo "⚠️  '$action' stopped with an error (see above). Back to the menu."
  done
}

if [[ -z "${1:-}" ]]; then
  menu                    # ./kind.sh  (or: lab)
else
  run_action "$1"         # ./kind.sh <action>: run once and exit, as before (good for scripts)
fi
