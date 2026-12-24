#!/usr/bin/env bash
#------------------------------------------------------------------------------#
# kops cluster runner
#
#   Terraform (kops/live)  ->  VPC + subnets            (tf.sh)
#   this script            ->  reads subnets from terraform output + AWS,
#                              renders cluster.tmpl.yaml, runs kops
#
# Usage:
#   ./kops.sh                    interactive menus
#   ./kops.sh <env> <action>     e.g. ./kops.sh dev render
#
# Actions:
#   render      fetch network -> write .build/<env>/cluster.yaml (no AWS changes)
#   create      render -> kops create -> preview -> confirm -> build cluster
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

if [[ -n "${1:-}" ]]; then ENV="$1"; else choose "Select environment:" "${ENVS[@]}"; ENV="$REPLY_ITEM"; fi
[[ " ${ENVS[*]} " == *" $ENV "* ]] || die "Unknown env '$ENV'. Found: ${ENVS[*]}"

ACTIONS=(render create apply validate kubeconfig delete)
if [[ -n "${2:-}" ]]; then
  ACTION="$2"
else
  choose "Select action:" \
    "render     - build cluster.yaml only (no changes)" \
    "create     - first-time cluster build" \
    "apply      - push spec changes + rolling update" \
    "validate   - wait for cluster healthy" \
    "kubeconfig - export admin kubeconfig" \
    "delete     - delete the cluster"
  ACTION="${REPLY_ITEM%% *}"
fi
[[ " ${ACTIONS[*]} " == *" $ACTION "* ]] || die "Unknown action '$ACTION'. Use: ${ACTIONS[*]}"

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

echo "------------------------------"
echo " Env     : $ENV"
echo " Cluster : $CLUSTER"
echo " Action  : $ACTION"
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

#--------------------------------- Actions ------------------------------------#
case "$ACTION" in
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
    echo "✅ Building. Takes ~5-10 min. Then: ./kops.sh $ENV validate"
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
    kops update cluster --name "$CLUSTER" --yes
    step "kops rolling-update cluster (preview)"
    kops rolling-update cluster --name "$CLUSTER"
    echo
    read -rp "Run rolling update now? (yes/no): " ans
    if [[ "$ans" == "yes" ]]; then
      kops rolling-update cluster --name "$CLUSTER" --yes
    else
      echo "Skipped. Later: kops rolling-update cluster --name $CLUSTER --yes"
    fi
    ;;

  validate)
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
