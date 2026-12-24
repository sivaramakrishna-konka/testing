#!/usr/bin/env bash
#------------------------------------------------------------------------------#
# Terraform project runner
#
# Layout it expects (any folder with live/ + env/ counts as a project):
#   terraform-aws/
#   ├── modules/
#   ├── <project>/live/                    root module
#   └── <project>/env/<env>/backend.hcl    state location
#                          /terraform.tfvars values
#
# Usage:
#   ./tf.sh                          interactive menus
#   ./tf.sh <project> <env> <action> no menus, e.g. ./tf.sh kops dev plan
#   actions: plan | apply | destroy | output
#------------------------------------------------------------------------------#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # works from any folder
cd "$ROOT_DIR"

die()  { echo "❌ $*" >&2; exit 1; }
step() { echo; echo "▶ $*"; }

# Pick from a list. Returns the chosen item in $REPLY_ITEM.
choose() {
  local prompt="$1"; shift
  local items=("$@") i n
  echo
  echo "$prompt"
  for i in "${!items[@]}"; do echo "  $((i + 1)). ${items[$i]}"; done
  read -rp "Enter number: " n
  [[ "$n" =~ ^[0-9]+$ ]] && ((n >= 1 && n <= ${#items[@]})) || die "Invalid choice."
  REPLY_ITEM="${items[$((n - 1))]}"
}

command -v terraform >/dev/null || die "terraform is not installed."

echo "=============================="
echo " Terraform Project Runner"
echo "=============================="

#------------------------------- Project --------------------------------------#
PROJECTS=()
for d in */; do
  d="${d%/}"
  [[ -d "$d/live" && -d "$d/env" ]] && PROJECTS+=("$d")
done
((${#PROJECTS[@]})) || die "No projects found (need <project>/live and <project>/env)."

if [[ -n "${1:-}" ]]; then
  PROJECT="$1"
  [[ " ${PROJECTS[*]} " == *" $PROJECT "* ]] || die "Unknown project '$PROJECT'. Found: ${PROJECTS[*]}"
else
  choose "Select project:" "${PROJECTS[@]}"; PROJECT="$REPLY_ITEM"
fi

#----------------------------- Environment ------------------------------------#
ENVS=()
for d in "$PROJECT"/env/*/; do ENVS+=("$(basename "$d")"); done
((${#ENVS[@]})) || die "No environments in $PROJECT/env/."

if [[ -n "${2:-}" ]]; then
  ENV="$2"
  [[ " ${ENVS[*]} " == *" $ENV "* ]] || die "Unknown env '$ENV'. Found: ${ENVS[*]}"
else
  choose "Select environment:" "${ENVS[@]}"; ENV="$REPLY_ITEM"
fi

#-------------------------------- Action --------------------------------------#
ACTIONS=(plan apply destroy output)
if [[ -n "${3:-}" ]]; then
  ACTION="$3"
  [[ " ${ACTIONS[*]} " == *" $ACTION "* ]] || die "Unknown action '$ACTION'. Use: ${ACTIONS[*]}"
else
  choose "Select action:" "plan    - preview only" "apply   - plan + apply (provision)" \
                          "destroy - plan destroy + apply" "output  - show outputs"
  ACTION="${REPLY_ITEM%% *}"
fi

#-------------------------------- Paths ---------------------------------------#
LIVE_PATH="$ROOT_DIR/$PROJECT/live"
ENV_PATH="$ROOT_DIR/$PROJECT/env/$ENV"
BACKEND="$ENV_PATH/backend.hcl"
TFVARS="$ENV_PATH/terraform.tfvars"
PLAN_FILE="$LIVE_PATH/$ENV-$ACTION.tfplan"

[[ -f "$BACKEND" ]] || die "Missing $BACKEND"
[[ -f "$TFVARS"  ]] || die "Missing $TFVARS"

echo
echo "------------------------------"
echo " Project : $PROJECT"
echo " Env     : $ENV"
echo " Action  : $ACTION"
echo " State   : $(awk -F'"' '/^ *key/ {print $2}' "$BACKEND")"
echo "------------------------------"

trap 'rm -f "$PLAN_FILE"' EXIT   # never leave old plan files lying around
cd "$LIVE_PATH"

#--------------------------------- Init ---------------------------------------#
# -reconfigure is required: without it, switching dev <-> prod keeps the old env's state
step "terraform init ($ENV)"
terraform init -reconfigure -input=false -backend-config="$BACKEND"

if [[ "$ACTION" == "output" ]]; then
  step "terraform output"
  terraform output
  exit 0
fi

#--------------------------- Format + Validate --------------------------------#
step "terraform fmt"
terraform fmt -recursive "$ROOT_DIR/modules" "$ROOT_DIR/$PROJECT"

step "terraform validate"
terraform validate

#--------------------------------- Plan ---------------------------------------#
DESTROY_FLAG=()
[[ "$ACTION" == "destroy" ]] && DESTROY_FLAG=(-destroy)

step "terraform plan ${DESTROY_FLAG[*]}"
set +e
time terraform plan "${DESTROY_FLAG[@]}" -input=false -var-file="$TFVARS" \
  -out="$PLAN_FILE" -detailed-exitcode
PLAN_RC=$?
set -e
# -detailed-exitcode: 0 = no changes, 1 = error, 2 = changes present
case $PLAN_RC in
  0) echo; echo "✅ No changes. Infrastructure matches the code."; exit 0 ;;
  1) die "Plan failed." ;;
esac

[[ "$ACTION" == "plan" ]] && { echo; echo "✅ Plan only. Nothing applied."; exit 0; }

#--------------------------------- Apply --------------------------------------#
echo
if [[ "$ACTION" == "destroy" ]]; then
  echo "⚠️  This DESTROYS everything above in '$PROJECT' / '$ENV'."
else
  echo "⚠️  This APPLIES the plan above to '$PROJECT' / '$ENV'."
fi

# prod: type the env name; other envs: type yes
if [[ "$ENV" == "prod" ]]; then
  read -rp "Type 'prod' to continue: " CONFIRM
  [[ "$CONFIRM" == "prod" ]] || die "Cancelled."
else
  read -rp "Type 'yes' to continue: " CONFIRM
  [[ "$CONFIRM" == "yes" ]] || die "Cancelled."
fi

# Applies exactly the plan that was reviewed (no re-plan, so no surprises)
step "terraform apply"
time terraform apply -input=false "$PLAN_FILE"

if [[ "$ACTION" == "apply" ]]; then
  step "terraform output"
  terraform output
fi

echo
echo "✅ Done: $PROJECT / $ENV / $ACTION"
