#!/usr/bin/env bash
#
# nightly-cleanup.sh
#
# Runs in AWS (works while your PC is off): EventBridge Scheduler triggers a Lambda
# every night that deletes the lab machines you forgot to delete (see lambda_function.py).
#
#   ./nightly-cleanup.sh install          create/update the Lambda, IAM roles and schedule (safe to re-run)
#   ./nightly-cleanup.sh test             dry run now: what would tonight's run delete?
#   ./nightly-cleanup.sh run-now          delete now (asks first)
#   ./nightly-cleanup.sh keep [always]    protect running lab machines tonight only (or every night)
#   ./nightly-cleanup.sh unkeep           remove that protection
#   ./nightly-cleanup.sh status           schedule, protected machines, last runs
#   ./nightly-cleanup.sh disable|enable   pause / resume the nightly run
#   ./nightly-cleanup.sh remove           delete everything this script created
#
# Settings (../lab.conf): REGION, ZONE_ID,
#   CLEANUP_TIME      HH:MM, 24-hour (default 00:00)
#   CLEANUP_TIMEZONE  IANA zone (default Asia/Kolkata)
#
# Optional: to also delete the GitLab runner at night, store a GitLab token with the
# manage_runner scope in SSM as /ec2-lab/gitlab-token (SecureString). Without it the
# offline runner is removed by the next `lab` Create (gitlab-runner-register.sh).
#
set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

command -v aws >/dev/null || die "aws CLI not found"
command -v python3 >/dev/null || die "python3 not found"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CONF="$HERE/../lab.conf"
REGION="" ZONE_ID="" CLEANUP_TIME="" CLEANUP_TIMEZONE=""
# shellcheck source=/dev/null
[[ -f $CONF ]] && . "$CONF"
REGION="${REGION:-${AWS_REGION:-$(aws configure get region 2>/dev/null || echo ap-south-1)}}"
CLEANUP_TIME="${CLEANUP_TIME:-00:00}"
CLEANUP_TIMEZONE="${CLEANUP_TIMEZONE:-Asia/Kolkata}"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"

NAME="ec2-lab-nightly-cleanup"
LAMBDA_ROLE="$NAME-lambda"
SCHED_ROLE="$NAME-scheduler"
LOG_GROUP="/aws/lambda/$NAME"
TOKEN_PARAM="/ec2-lab/gitlab-token"
ROLES="docker-host,gitlab-runner"
RUNTIME="python3.13"

[[ $CLEANUP_TIME =~ ^([01]?[0-9]|2[0-3]):([0-5][0-9])$ ]] || die "CLEANUP_TIME must be HH:MM (got '$CLEANUP_TIME')"
HOUR=$((10#${BASH_REMATCH[1]})); MINUTE=$((10#${BASH_REMATCH[2]}))
CRON="cron($MINUTE $HOUR * * ? *)"

ACCOUNT=""
account() { [[ -n $ACCOUNT ]] || ACCOUNT=$(aws sts get-caller-identity --query Account --output text); echo "$ACCOUNT"; }
function_arn() { echo "arn:aws:lambda:$REGION:$(account):function:$NAME"; }

# ---------- install ----------
ensure_role() {  # ensure_role NAME SERVICE TRUST_CONDITION_JSON POLICY_JSON
  local role=$1 service=$2 condition=$3 policy=$4
  local trust="{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"$service\"},\"Action\":\"sts:AssumeRole\"$condition}]}"
  if aws iam get-role --role-name "$role" >/dev/null 2>&1; then
    aws iam update-assume-role-policy --role-name "$role" --policy-document "$trust"
  else
    aws iam create-role --role-name "$role" --assume-role-policy-document "$trust" \
      --description "ec2-lab nightly cleanup" --tags Key=Project,Value=ec2-lab >/dev/null
    log "Created IAM role $role"
  fi
  aws iam put-role-policy --role-name "$role" --policy-name "$NAME" --policy-document "$policy"
}

lambda_policy() {
  local a; a=$(account)
  cat <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {"Sid": "Logs", "Effect": "Allow",
     "Action": ["logs:CreateLogStream", "logs:PutLogEvents"],
     "Resource": "arn:aws:logs:$REGION:$a:log-group:$LOG_GROUP:*"},
    {"Sid": "Describe", "Effect": "Allow",
     "Action": ["ec2:DescribeInstances", "ec2:DescribeSecurityGroups"], "Resource": "*"},
    {"Sid": "CancelSpotRequests", "Effect": "Allow",
     "Action": "ec2:CancelSpotInstanceRequests", "Resource": "*"},
    {"Sid": "OnlyLabInstances", "Effect": "Allow",
     "Action": ["ec2:TerminateInstances", "ec2:DeleteTags"],
     "Resource": "arn:aws:ec2:$REGION:$a:instance/*",
     "Condition": {"StringEquals": {"ec2:ResourceTag/Role": ["docker-host", "gitlab-runner"]}}},
    {"Sid": "OnlyLabSecurityGroups", "Effect": "Allow",
     "Action": ["ec2:DeleteSecurityGroup", "ec2:RevokeSecurityGroupIngress"],
     "Resource": "arn:aws:ec2:$REGION:$a:security-group/*",
     "Condition": {"StringEquals": {"ec2:ResourceTag/Name": ["docker-host-sg", "gitlab-runner-sg"]}}},
    {"Sid": "OnlyLabZone", "Effect": "Allow",
     "Action": ["route53:ListResourceRecordSets", "route53:ChangeResourceRecordSets"],
     "Resource": "arn:aws:route53:::hostedzone/${ZONE_ID:-none}"},
    {"Sid": "OptionalGitLabToken", "Effect": "Allow",
     "Action": "ssm:GetParameter",
     "Resource": "arn:aws:ssm:$REGION:$a:parameter$TOKEN_PARAM"}
  ]
}
EOF
}

package() {  # zip lambda_function.py into $1
  python3 - "$HERE/lambda_function.py" "$1" <<'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[2], "w", zipfile.ZIP_DEFLATED) as z:
    z.write(sys.argv[1], "lambda_function.py")
EOF
}

schedule_args() {  # schedule_args STATE
  printf '%s\0' --name "$NAME" \
    --schedule-expression "$CRON" --schedule-expression-timezone "$CLEANUP_TIMEZONE" \
    --flexible-time-window Mode=OFF --state "$1" \
    --description "Delete forgotten ec2-lab machines at $CLEANUP_TIME $CLEANUP_TIMEZONE" \
    --target "{\"Arn\":\"$(function_arn)\",\"RoleArn\":\"arn:aws:iam::$(account):role/$SCHED_ROLE\",\"Input\":\"{}\",\"RetryPolicy\":{\"MaximumRetryAttempts\":2}}"
}

put_schedule() {  # put_schedule STATE
  local -a args; mapfile -d '' args < <(schedule_args "$1")
  local i
  for i in $(seq 10); do                        # new IAM roles take a few seconds to be usable
    local quiet=/dev/null; (( i == 10 )) && quiet=/dev/stderr   # show the error only on the last try
    if aws scheduler get-schedule --name "$NAME" >/dev/null 2>&1; then
      aws scheduler update-schedule "${args[@]}" >/dev/null 2>"$quiet" && return 0
    else
      aws scheduler create-schedule "${args[@]}" >/dev/null 2>"$quiet" && return 0
    fi
    sleep 6
  done
  die "Could not create/update the schedule"
}

do_install() {
  [[ -n $ZONE_ID ]] || warn "ZONE_ID not set in lab.conf: DNS records won't be cleaned"
  local a; a=$(account)
  log "Installing $NAME in $REGION (account $a): every day at $CLEANUP_TIME $CLEANUP_TIMEZONE"

  aws logs create-log-group --log-group-name "$LOG_GROUP" 2>/dev/null || true
  aws logs put-retention-policy --log-group-name "$LOG_GROUP" --retention-in-days 30

  ensure_role "$LAMBDA_ROLE" lambda.amazonaws.com "" "$(lambda_policy)"
  local tmp; tmp=$(mktemp -d); package "$tmp/function.zip"
  local env="{\"Variables\":{\"ROLES\":\"$ROLES\",\"ZONE_ID\":\"$ZONE_ID\",\"INCLUDE_STOPPED\":\"false\",\"GITLAB_TOKEN_PARAM\":\"$TOKEN_PARAM\"}}"
  if aws lambda get-function --function-name "$NAME" >/dev/null 2>&1; then
    aws lambda update-function-code --function-name "$NAME" --zip-file "fileb://$tmp/function.zip" >/dev/null
    aws lambda wait function-updated-v2 --function-name "$NAME"
    aws lambda update-function-configuration --function-name "$NAME" --runtime "$RUNTIME" \
      --handler lambda_function.handler --timeout 600 --memory-size 128 --environment "$env" >/dev/null
    log "Updated Lambda $NAME"
  else
    local i ok=0
    for i in $(seq 10); do                      # the new role may not be assumable yet
      if aws lambda create-function --function-name "$NAME" --runtime "$RUNTIME" \
           --role "arn:aws:iam::$a:role/$LAMBDA_ROLE" --handler lambda_function.handler \
           --zip-file "fileb://$tmp/function.zip" --timeout 600 --memory-size 128 \
           --environment "$env" --tags Project=ec2-lab \
           --description "Delete forgotten ec2-lab machines" >/dev/null 2>&1; then ok=1; break; fi
      sleep 6
    done
    (( ok )) || die "Could not create the Lambda function (run again to see the error)"
    log "Created Lambda $NAME"
  fi
  rm -rf "$tmp"
  aws lambda wait function-active-v2 --function-name "$NAME"
  aws lambda wait function-updated-v2 --function-name "$NAME"

  ensure_role "$SCHED_ROLE" scheduler.amazonaws.com \
    ",\"Condition\":{\"StringEquals\":{\"aws:SourceAccount\":\"$a\"}}" \
    "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"lambda:InvokeFunction\",\"Resource\":\"$(function_arn)\"}]}"
  put_schedule ENABLED
  log "Schedule $NAME: $CRON in $CLEANUP_TIMEZONE"
  log "Done. Try: $0 test"
}

# ---------- run ----------
invoke() {  # invoke PAYLOAD_JSON
  local tmp; tmp=$(mktemp -d)
  printf '%s' "$1" > "$tmp/in.json"
  aws --cli-read-timeout 700 lambda invoke --function-name "$NAME" --cli-binary-format raw-in-base64-out \
    --payload "fileb://$tmp/in.json" "$tmp/out.json" --query 'FunctionError' --output text > "$tmp/err" \
    || { rm -rf "$tmp"; die "Lambda not installed? Run: $0 install"; }
  python3 - "$tmp/out.json" "$(cat "$tmp/err")" <<'EOF'
import json, sys
out = json.load(open(sys.argv[1]))
if sys.argv[2] not in ("None", ""):
    print("Lambda error:", json.dumps(out, indent=2)); sys.exit(1)
print("  would delete:" if out.get("dry_run") else "  deleted:", ", ".join(out["delete"]) or "nothing")
print("  kept        :", ", ".join(out["keep"]) or "nothing")
EOF
  rm -rf "$tmp"
}

lab_instances() {  # running/stopped lab instance IDs
  aws ec2 describe-instances --filters "Name=tag:Role,Values=$ROLES" \
    "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' --output text
}

do_keep() {
  local mode=${1:-once} ids
  [[ $mode == once || $mode == always ]] || die "keep [always]"
  ids=$(lab_instances); [[ -n $ids ]] || { log "No lab machines running"; return 0; }
  # shellcheck disable=SC2086
  aws ec2 create-tags --resources $ids --tags "Key=KeepAlive,Value=$mode"
  if [[ $mode == once ]]; then log "Kept tonight only: $ids"; else log "Kept every night until '$0 unkeep': $ids"; fi
}

do_unkeep() {
  local ids; ids=$(lab_instances); [[ -n $ids ]] || { log "No lab machines running"; return 0; }
  # shellcheck disable=SC2086
  aws ec2 delete-tags --resources $ids --tags Key=KeepAlive
  log "Removed KeepAlive from: $ids"
}

do_status() {
  aws scheduler get-schedule --name "$NAME" \
    --query '{State:State,Schedule:ScheduleExpression,TimeZone:ScheduleExpressionTimezone}' --output table 2>/dev/null \
    || { warn "Not installed. Run: $0 install"; return 0; }
  echo "Lab machines:"
  aws ec2 describe-instances --filters "Name=tag:Role,Values=$ROLES" \
    "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,InstanceId,State.Name,Tags[?Key==`KeepAlive`]|[0].Value]' \
    --output text | awk '{printf "  %-14s %-20s %-9s KeepAlive=%s\n", $1, $2, $3, $4}'
  echo "Last runs (7 days):"
  aws logs filter-log-events --log-group-name "$LOG_GROUP" --start-time $(( ($(date +%s) - 7*86400) * 1000 )) \
    --filter-pattern '"plan:"' --query 'events[].message' --output text 2>/dev/null \
    | tr '\t' '\n' | sed -n 's/.*plan: /  /p' | tail -n 7 || true
}

do_remove() {
  aws scheduler delete-schedule --name "$NAME" 2>/dev/null && log "Deleted schedule" || true
  aws lambda delete-function --function-name "$NAME" 2>/dev/null && log "Deleted Lambda" || true
  local r
  for r in "$LAMBDA_ROLE" "$SCHED_ROLE"; do
    aws iam delete-role-policy --role-name "$r" --policy-name "$NAME" 2>/dev/null || true
    aws iam delete-role --role-name "$r" 2>/dev/null && log "Deleted role $r" || true
  done
  aws logs delete-log-group --log-group-name "$LOG_GROUP" 2>/dev/null && log "Deleted log group" || true
}

case ${1:-} in
  install) do_install ;;
  test)    log "Dry run (nothing is deleted):"; invoke '{"dry_run": true}' ;;
  run-now)
    read -rp "Delete all unprotected lab machines NOW? Type DELETE: " ans
    [[ $ans == DELETE ]] || { log "Cancelled"; exit 0; }
    log "Running cleanup (takes 1-3 minutes)..."; invoke '{}' ;;
  keep)    do_keep "${2:-once}" ;;
  unkeep)  do_unkeep ;;
  status)  do_status ;;
  disable) put_schedule DISABLED; log "Nightly cleanup paused" ;;
  enable)  put_schedule ENABLED;  log "Nightly cleanup resumed: $CLEANUP_TIME $CLEANUP_TIMEZONE" ;;
  remove)  do_remove ;;
  *)       sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0" ;;
esac
