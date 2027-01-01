#!/usr/bin/env bash
#------------------------------------------------------------------------------#
# kops cluster runner
#
#   Terraform (kops/live)  ->  VPC + subnets            (tf.sh)
#   this script            ->  reads subnets from terraform output + AWS,
#                              renders cluster.tmpl.yaml, runs kops
#
# Usage:
#   ./kops.sh                    menu (comes back after each action, q quits)
#   ./kops.sh <env>              menu for that env
#   ./kops.sh <env> <action>     run one action and exit, e.g. ./kops.sh dev render
#
# Actions:
#   status      cluster, instance groups, nodes, EBS volumes (read-only)
#   render      fetch network -> write .build/<env>/cluster.yaml (no AWS changes)
#   create      render -> kops create -> preview -> confirm -> build -> validate
#   recreate    delete (type name) -> create -> validate, in one go
#   apply       render -> spec diff -> replace -> preview -> confirm -> update -> rolling-update
#   validate    wait until the cluster is healthy (up to 15m)
#   kubeconfig  write admin kubeconfig to ~/.kube/config (valid 18h)
#   delete      preview -> type cluster name -> delete ALL kops resources
#------------------------------------------------------------------------------#
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # works from any folder
TF_DIR="$DIR/../live"
TEMPLATE="$DIR/cluster.tmpl.yaml"

die()  { echo "❌ $*" >&2; exit 1; }
step() { echo; echo "▶ $*"; }

choose() {
  local prompt="$1"; shift
  local items=("$@") i n
  echo; echo "$prompt"
  for i in "${!items[@]}"; do echo "  $((i + 1)). ${items[$i]}"; done
  read -rp "Enter number: " n
  [[ "$n" =~ ^[0-9]+$ ]] && ((n >= 1 && n <= ${#items[@]})) || die "Invalid choice."
  REPLY_ITEM="${items[$((n - 1))]}"
}

confirm() {   # prod: type 'prod', others: type 'yes'
  local want="yes" ans
  [[ "$ENV" == "prod" ]] && want="prod"
  read -rp "$1 Type '$want' to continue: " ans
  [[ "$ans" == "$want" ]] || die "Cancelled."
}

for c in kops terraform aws curl; do command -v "$c" >/dev/null || die "$c is not installed."; done

#------------------------------ Env + action ----------------------------------#
ENVS=()
for f in "$DIR"/values/*.yaml; do ENVS+=("$(basename "$f" .yaml)"); done

if [[ -n "${1:-}" ]]; then
  ENV="$1"
elif ((${#ENVS[@]} == 1)); then
  ENV="${ENVS[0]}"                      # only one env: no need to ask
else
  choose "Select environment:" "${ENVS[@]}"; ENV="$REPLY_ITEM"
fi
[[ " ${ENVS[*]} " == *" $ENV "* ]] || die "Unknown env '$ENV'. Found: ${ENVS[*]}"

ACTIONS=(status render create apply validate kubeconfig recreate delete)
ACTION="${2:-menu}"
[[ "$ACTION" == menu || " ${ACTIONS[*]} " == *" $ACTION "* ]] ||
  die "Unknown action '$ACTION'. Use: ${ACTIONS[*]}"

#------------------------------- Settings -------------------------------------#
VALUES="$DIR/values/$ENV.yaml"
ENV_DIR="$DIR/../env/$ENV"
BUILD="$DIR/.build/$ENV"
NETWORK="$BUILD/network.yaml"
RENDERED="$BUILD/cluster.yaml"

value() {   # top-level scalar from values file: value clusterName
  # Split on the FIRST ": " only (values like s3://... contain ':' too)
  local v
  v=$(awk -v k="$1" 'index($0, k ": ") == 1 { v = substr($0, length(k) + 3); sub(/ +#.*/, "", v); gsub(/"/, "", v); print v; exit }' "$VALUES")
  [[ -n "$v" ]] || die "Missing '$1' in $VALUES"
  echo "$v"
}

CLUSTER="$(value clusterName)"
export AWS_PROFILE="$(value awsProfile)"
export AWS_REGION="$(value region)"
export KOPS_STATE_STORE="${KOPS_STATE_STORE:-$(value stateStore)}"   # env var overrides (testing)
# A bare path (e.g. "s3") makes kops write to a LOCAL folder; nodes can't read it and never join.
[[ "$KOPS_STATE_STORE" == s3://* || "$KOPS_STATE_STORE" == file://* ]] ||
  die "Bad state store '$KOPS_STATE_STORE' (must start with s3://)."

nested() {   # value under a top-level block: nested dns type
  awk -v b="$1:" -v k="$2:" '$1 == b { f = 1; next } /^[^ #]/ { f = 0 } f && $1 == k { print $2; exit }' "$VALUES"
}
DNS_TYPE="$(nested dns type)"
API_MODE="$(nested api mode)"
[[ "$DNS_TYPE" == "public" || "$DNS_TYPE" == "none" ]] || die "dns.type must be public or none (got '$DNS_TYPE')."
[[ "$API_MODE" == "dns" || "$API_MODE" == "loadBalancer" ]] || die "api.mode must be dns or loadBalancer (got '$API_MODE')."
if [[ "$DNS_TYPE" == "none" ]]; then
  [[ "$CLUSTER" == *.k8s.local ]] || die "dns.type none needs a clusterName ending in .k8s.local."
  [[ "$API_MODE" == "loadBalancer" ]] || die "api.mode dns needs dns.type public (nothing to point a name at)."
else
  [[ "$CLUSTER" == *".$(nested dns zone)" ]] || die "clusterName '$CLUSTER' must be a subdomain of dns.zone."
fi

echo "------------------------------"
echo " Env     : $ENV"
echo " Cluster : $CLUSTER"
echo " State   : $KOPS_STATE_STORE"
echo "------------------------------"

cluster_exists() { kops get cluster --name "$CLUSTER" >/dev/null 2>&1; }

#-------------------------- Network from Terraform ----------------------------#
# Writes .build/<env>/network.yaml:
#   network: { vpcId, vpcCidr, web: [{id, zone, cidr}], app: [...] }
#   myIp: x.x.x.x/32
subnet_list() {   # subnet_list <tier> <terraform output name>
  local tier="$1" ids
  ids=$(terraform -chdir="$TF_DIR" output -json "$2" | tr -d '[]" \n' | tr ',' ' ')
  if [[ -z "$ids" ]]; then echo "  $tier: []"; return; fi
  echo "  $tier:"
  # shellcheck disable=SC2086
  aws ec2 describe-subnets --subnet-ids $ids \
    --query 'Subnets[].[SubnetId,AvailabilityZone,CidrBlock]' --output text |
    sort -k2 |
    while read -r id az cidr; do echo "  - {id: $id, zone: $az, cidr: $cidr}"; done
}

fetch_network() {
  step "Reading network from Terraform state ($ENV)"
  # -reconfigure: make sure we read THIS env's state, not whatever was init'ed last
  terraform -chdir="$TF_DIR" init -reconfigure -input=false \
    -backend-config="$ENV_DIR/backend.hcl" >/dev/null || die "terraform init failed."

  local vpc_id vpc_cidr my_ip
  vpc_id=$(terraform -chdir="$TF_DIR" output -raw vpc_id) || die "No vpc_id output. Run: tfr kops $ENV apply"
  vpc_cidr=$(aws ec2 describe-vpcs --vpc-ids "$vpc_id" --query 'Vpcs[0].CidrBlock' --output text)
  my_ip=$(curl -fsS https://checkip.amazonaws.com | tr -d '[:space:]')

  mkdir -p "$BUILD"
  {
    echo "# Generated by kops.sh from terraform output ($ENV). Do not edit."
    echo "network:"
    echo "  vpcId: $vpc_id"
    echo "  vpcCidr: $vpc_cidr"
    subnet_list web web_subnet_ids
    subnet_list app app_subnet_ids
    echo "myIp: $my_ip/32"
  } > "$NETWORK"
  cat "$NETWORK"

  grep -q 'web: \[\]' "$NETWORK" && die "No web subnets found in Terraform output."
  if [[ "$(value topology)" == "private" ]] && grep -q 'app: \[\]' "$NETWORK"; then
    die "topology=private needs app subnets."
  fi
}

render() {
  fetch_network
  step "Rendering $RENDERED"
  kops toolbox template --name "$CLUSTER" --template "$TEMPLATE" \
    --values "$VALUES" --values "$NETWORK" --out "$RENDERED"
  echo "✅ Rendered: $RENDERED"
}

#------------------------- Wait for the API DNS record ------------------------#
# dns-controller creates api.<cluster> in Route53 only after the control plane boots.
# Looking the name up BEFORE that makes the local resolver cache "no such host"
# for up to 15 min (Route53 negative TTL). So: ask the Route53 API first (no cache),
# and only let kops/kubectl resolve the name once the record holds a real IP.
wait_api_record() {
  local zone_id ip i
  zone_id=$(aws route53 list-hosted-zones-by-name --dns-name "$(nested dns zone)" \
    --query 'HostedZones[0].Id' --output text)
  step "Waiting for api.$CLUSTER in Route53 (created after the control plane boots)"
  for ((i = 0; i < 90; i++)); do   # 90 x 10s = 15 min
    ip=$(aws route53 list-resource-record-sets --hosted-zone-id "$zone_id" \
      --query "ResourceRecordSets[?Name=='api.$CLUSTER.' && Type=='A'].ResourceRecords[0].Value | [0]" \
      --output text)
    # 203.0.113.123 = kops placeholder before dns-controller writes the real IP
    if [[ "$ip" != "None" && "$ip" != "203.0.113.123" ]]; then
      echo "✅ api.$CLUSTER -> $ip"
      return
    fi
    printf '.'; sleep 10
  done
  echo; echo "⚠️  Record still missing after 15m; check the control-plane instance."
}

#--------------------------------- Actions ------------------------------------#
run() {
case "$1" in
  status)
    if ! cluster_exists; then echo "Cluster $CLUSTER does not exist (state: $KOPS_STATE_STORE)."; return; fi
    step "Cluster + instance groups"
    kops get cluster --name "$CLUSTER"; echo
    kops get ig --name "$CLUSTER"
    step "Nodes"
    timeout 20 kubectl get nodes -o wide 2>/dev/null || echo "(API not reachable: cluster still building, or kubeconfig expired -> kubeconfig)"
    step "EBS volumes"
    aws ec2 describe-volumes --filters "Name=tag:KubernetesCluster,Values=$CLUSTER" \
      --query 'Volumes[].[Tags[?Key==`Name`].Value|[0],Size,VolumeType,State]' --output table
    ;;

  render)
    render
    ;;

  create)
    cluster_exists && die "$CLUSTER already exists. Use: apply"
    render
    step "kops create -f (stores spec in state store, no AWS resources yet)"
    kops create -f "$RENDERED"
    step "kops update cluster (preview)"
    kops update cluster --name "$CLUSTER"
    echo
    confirm "⚠️  This CREATES the AWS resources above for '$CLUSTER'."
    step "kops update cluster --yes"
    kops update cluster --name "$CLUSTER" --yes --admin
    echo
    echo "✅ Building. Takes ~5-10 min. Waiting for it to become healthy..."
    run validate
    ;;

  recreate)
    if cluster_exists; then run delete; else echo "$CLUSTER does not exist yet, creating it."; fi
    run create
    ;;

  apply)
    cluster_exists || die "$CLUSTER does not exist. Use: create"
    render
    step "Spec diff (state store -> rendered)"
    diff -u <(kops get --name "$CLUSTER" -o yaml) "$RENDERED" || true
    echo
    confirm "Replace the stored spec with the rendered one?"
    kops replace -f "$RENDERED"
    step "kops update cluster (preview)"
    kops update cluster --name "$CLUSTER"
    echo
    confirm "⚠️  This APPLIES the changes above to '$CLUSTER'."
    kops update cluster --name "$CLUSTER" --yes --admin   # --admin: keep a working kubeconfig
    step "kops rolling-update cluster (preview)"
    local rolled=yes plan
    plan=$(kops rolling-update cluster --name "$CLUSTER" 2>&1) || true
    echo "$plan"
    if grep -q NeedsUpdate <<<"$plan"; then
      echo
      read -rp "Run rolling update now? (yes/no): " ans
      if [[ "$ans" == "yes" ]]; then
        kops rolling-update cluster --name "$CLUSTER" --yes
      else
        rolled=no
        echo "Skipped. Later: kops rolling-update cluster --name $CLUSTER --yes"
      fi
    else
      echo "✅ No instances need replacing."
    fi
    # Remove AWS resources the spec no longer has (old SG rules etc.).
    # Only once all instances run the new config, else old ones could lose access.
    if [[ "$rolled" == yes ]]; then
      step "Cleaning up resources no longer in the spec (--prune)"
      kops update cluster --name "$CLUSTER" --yes --prune --admin
    else
      echo "Prune skipped (rolling update pending). It runs on the next apply."
    fi
    ;;

  validate)
    [[ "$DNS_TYPE" == "public" ]] && wait_api_record
    kops export kubeconfig --name "$CLUSTER" --admin >/dev/null
    kops validate cluster --name "$CLUSTER" --wait 15m
    ;;

  kubeconfig)
    kops export kubeconfig --name "$CLUSTER" --admin
    ;;

  delete)
    cluster_exists || die "$CLUSTER does not exist."
    step "kops delete cluster (preview)"
    kops delete cluster --name "$CLUSTER"
    echo
    read -rp "⚠️  Type the cluster name '$CLUSTER' to DELETE it: " ans
    [[ "$ans" == "$CLUSTER" ]] || die "Cancelled."
    kops delete cluster --name "$CLUSTER" --yes
    echo "✅ Deleted. VPC is untouched (Terraform owns it)."
    ;;
esac
}

#----------------------------------- Main -------------------------------------#
if [[ "$ACTION" != menu ]]; then run "$ACTION"; exit; fi

while true; do
  echo
  echo "========== kops: $CLUSTER ($ENV) =========="
  echo "  1) status      cluster, nodes, volumes (read-only)"
  echo "  2) render      build .build/$ENV/cluster.yaml only"
  echo "  3) create      first build -> waits until healthy"
  echo "  4) apply       push values/template changes + rolling update"
  echo "  5) validate    wait until healthy"
  echo "  6) kubeconfig  export admin kubeconfig (18h)"
  echo "  7) recreate    delete + create + validate"
  echo "  8) delete      delete the cluster"
  echo "  q) quit"
  read -rp "Choose: " n || break               # Ctrl+D quits too
  case "$n" in
    q|Q) break ;;
    [1-8])
      # Subshell: an error or "Cancelled" ends only this action, then back to the menu.
      # (set -e is re-enabled inside: bash ignores it in "cmd || ..." / "if cmd" contexts.)
      set +e; ( set -e; run "${ACTIONS[$((n - 1))]}" ); rc=$?; set -e
      ((rc == 0)) || echo "↩ action stopped (exit $rc), back to menu"
      ;;
    *) echo "Invalid choice." ;;
  esac
done
