#!/usr/bin/env bash
#
# gitlab-runner-register.sh
#
# Two steps:
#   1. Get a runner token from GitLab   (glab api POST /user/runners)
#   2. Pass it to the runner server     (gitlab-runner register over SSH)
#
#   ./gitlab-runner-register.sh register   --host <ip-or-dns> [--instance-id i-...] [--group-id ID]
#   ./gitlab-runner-register.sh unregister --instance-id i-...
#
# ec2-lab.sh runs "register" right after creating gitlab-runner and
# "unregister" before deleting it.
#
# Which group:
#   --group-id ID    this run only (not saved); use it to add a runner for another group
#   GROUP_ID         default group in lab.conf
#   RUNNER_TARGET_ID used when GROUP_ID is empty, and for project runners
#
# One machine can serve several groups: the first registration installs and
# registers; later ones (other groups) add another runner entry on the same machine.
# Each runner is recorded as an EC2 tag (GitLabRunner:<type>:<id> = runner ID), so a
# group that already has a runner on the machine is skipped, and "unregister"
# removes every runner of the machine from GitLab.
#
# Needs: glab logged in (`glab auth login`). Settings in lab.conf (asked once if missing):
#   GITLAB_URL        https://gitlab.com or your self-hosted URL
#   RUNNER_TYPE       instance (admin, self-hosted only) | group | project
#   GROUP_ID          default group: numeric ID (or path / URL)
#   RUNNER_TARGET_ID  group or project ID, path or URL (used when GROUP_ID is empty)
#   RUNNER_TAGS       comma-separated; untagged jobs run on this runner too
#   RUNNER_CONCURRENT jobs the runner machine runs in parallel (default 2)
#
set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

for c in glab aws python3 ssh scp; do command -v "$c" >/dev/null || die "$c not found"; done

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CONF="$SCRIPT_DIR/lab.conf"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new)
DEFAULT_IMAGE="alpine:latest"

GITLAB_URL="" RUNNER_TYPE="" GROUP_ID="" RUNNER_TARGET_ID="" RUNNER_TAGS="" RUNNER_CONCURRENT=""
# shellcheck source=/dev/null
[[ -f $CONF ]] && . "$CONF"

# conf_set KEY VALUE: set one key in lab.conf in place (comments and order kept), append if new.
conf_set() {
  local line
  line=$(printf '%s=%q' "$1" "$2")
  if [[ -f $CONF ]] && grep -q "^$1=" "$CONF"; then
    K="$1=" L="$line" awk 'index($0, ENVIRON["K"]) == 1 { c = ""; if (match($0, /[ \t]+#.*/)) c = substr($0, RSTART); print ENVIRON["L"] c; next } { print }' "$CONF" > "$CONF.tmp"
  else
    { [[ -f $CONF ]] && cat "$CONF"; echo "$line"; } > "$CONF.tmp"
  fi
  mv "$CONF.tmp" "$CONF"
}

ask_once() {  # ask_once KEY "Prompt" default: ask only if KEY isn't saved yet
  [[ -n ${!1} ]] && return 0
  local reply
  read -rp "$2 [$3]: " reply || die "No input"
  printf -v "$1" '%s' "${reply:-$3}"
  conf_set "$1" "${!1}"
}

# gl METHOD PATH [key=value...]: glab API call; response in GL_OUT, error in GL_ERROR.
# glab exits 0 even on HTTP errors, so anything it prints to stderr counts as a failure.
gl() {
  local method=$1 path=$2 kv err
  local -a fields=()
  shift 2
  for kv; do fields+=(-f "$kv"); done
  err=$(mktemp)
  GL_OUT=$(glab api --hostname "$GITLAB_HOST" -X "$method" "$path" ${fields[@]+"${fields[@]}"} 2>"$err") || true
  GL_ERROR=$(<"$err"); rm -f "$err"
  [[ -z $GL_ERROR ]]
}

# resolve_id <group|project> <id, path or URL>: print the numeric ID
resolve_id() {
  local type=$1 v=$2 enc
  v=${v#"$GITLAB_URL"/}; v=${v#groups/}; v=${v%/}          # https://gitlab.com/groups/x/ -> x
  if [[ $v =~ ^[0-9]+$ ]]; then echo "$v"; return 0; fi
  enc=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$v")
  gl GET "${type}s/$enc" || die "$type '$v' not found on $GITLAB_HOST: $GL_ERROR"
  python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$GL_OUT"
}

# Sets RUNNER_TYPE and TARGET_ID for this run.
settings() {
  ask_once GITLAB_URL "GitLab URL" "https://gitlab.com"
  GITLAB_URL=${GITLAB_URL%/}
  GITLAB_HOST=${GITLAB_URL#*://}; GITLAB_HOST=${GITLAB_HOST%%/*}

  if [[ -n $GROUP_OVERRIDE ]]; then                       # --group-id: this run only
    RUNNER_TYPE=group
    TARGET_ID=$(resolve_id group "$GROUP_OVERRIDE") || exit 1
  else
    [[ -z $RUNNER_TYPE && -n $GROUP_ID ]] && RUNNER_TYPE=group
    ask_once RUNNER_TYPE "Runner type: instance (admin, self-hosted) | group | project" "group"
    case $RUNNER_TYPE in instance|group|project) ;; *) die "RUNNER_TYPE must be instance, group or project (fix it in $CONF)" ;; esac
    if [[ $RUNNER_TYPE == group && ( -n $GROUP_ID || -z $RUNNER_TARGET_ID ) ]]; then
      ask_once GROUP_ID "Default group ID (the number on the group's page)" ""   # saved to lab.conf
      TARGET_ID=$(resolve_id group "$GROUP_ID") || exit 1
    elif [[ $RUNNER_TYPE != instance ]]; then             # older RUNNER_TARGET_ID setting / project runners
      ask_once RUNNER_TARGET_ID "$RUNNER_TYPE ID, path or URL (e.g. konka-devops)" ""
      TARGET_ID=$(resolve_id "$RUNNER_TYPE" "$RUNNER_TARGET_ID") || exit 1
      [[ $TARGET_ID == "$RUNNER_TARGET_ID" ]] || conf_set RUNNER_TARGET_ID "$TARGET_ID"
    fi
  fi
  ask_once RUNNER_TAGS "Runner tags (comma-separated)" "docker,ec2"
}

# Older versions tagged the instance GitLabRunnerId=<id> without saying which group.
# Look the runner up once and re-tag it as GitLabRunner:<type>:<id>, so duplicates are detected.
migrate_legacy_tag() {
  local legacy type target
  legacy=$(aws ec2 describe-tags --filters "Name=resource-id,Values=$INSTANCE_ID" "Name=key,Values=GitLabRunnerId" \
    --query 'Tags[0].Value' --output text)
  [[ $legacy =~ ^[0-9]+$ ]] || return 0
  if gl GET "runners/$legacy"; then
    read -r type target < <(python3 -c '
import json, sys
d = json.load(sys.stdin)
t = d["runner_type"].replace("_type", "")
ids = [x["id"] for x in d.get("groups", []) + d.get("projects", [])]
print(t, ids[0] if ids else "all")' <<<"$GL_OUT")
    aws ec2 create-tags --resources "$INSTANCE_ID" --tags "Key=GitLabRunner:$type:$target,Value=$legacy"
    log "Recorded existing runner #$legacy as $type $target"
  elif [[ $GL_ERROR != *404* ]]; then
    return 0                                   # can't tell right now; leave the old tag alone
  fi
  aws ec2 delete-tags --resources "$INSTANCE_ID" --tags "Key=GitLabRunnerId"
}

# Runners whose EC2 instance is gone (e.g. deleted by the nightly cleanup) stay "offline" in GitLab.
# Remove our own ones ("gitlab-runner i-...") that aren't online and whose instance no longer exists.
cleanup_stale_runners() {
  [[ $RUNNER_TYPE == group && -n $TARGET_ID ]] || return 0
  gl GET "groups/$TARGET_ID/runners?type=group_type&per_page=100" || return 0
  local id iid state
  while read -r id iid; do
    state=$(aws ec2 describe-instances --instance-ids "$iid" \
      --query 'Reservations[0].Instances[0].State.Name' --output text 2>/dev/null || echo gone)
    case $state in pending|running|stopping|stopped) continue ;; esac
    gl DELETE "runners/$id" >/dev/null && log "Removed stale runner #$id (instance $iid: $state)"
  done < <(python3 -c '
import json, re, sys
for r in json.load(sys.stdin):
    m = re.match(r"gitlab-runner (i-[0-9a-f]+)", r.get("description") or "")
    if m and r.get("status") != "online":
        print(r["id"], m.group(1))' <<<"$GL_OUT")
}

do_register() {
  [[ -n $HOST ]] || die "--host is required"
  settings
  local where="$RUNNER_TYPE${TARGET_ID:+ $TARGET_ID}"
  local tag_key="GitLabRunner:$RUNNER_TYPE:${TARGET_ID:-all}"

  log "Waiting for $HOST to finish its first-boot install"
  for i in $(seq 1 36); do
    ssh "${SSH_OPTS[@]}" "ubuntu@$HOST" true 2>/dev/null && break
    (( i == 36 )) && die "SSH to $HOST is not reachable after 3 minutes"
    sleep 5
  done
  ssh "${SSH_OPTS[@]}" "ubuntu@$HOST" 'cloud-init status --wait >/dev/null' || true

  local existing
  existing=$(ssh "${SSH_OPTS[@]}" "ubuntu@$HOST" 'sudo grep -cs "^\[\[runners\]\]" /etc/gitlab-runner/config.toml || true')
  existing=${existing:-0}
  if (( existing > 0 )); then
    [[ -z $INSTANCE_ID ]] || migrate_legacy_tag
    if [[ -n $INSTANCE_ID ]]; then
      local have
      have=$(aws ec2 describe-tags --filters "Name=resource-id,Values=$INSTANCE_ID" "Name=key,Values=$tag_key" \
        --query 'Tags[0].Value' --output text)
      [[ $have == None || -z $have ]] || { log "$HOST already has runner #$have for $where; nothing to do"; return 0; }
    elif [[ -z $GROUP_OVERRIDE ]]; then
      log "$HOST is already registered; nothing to do (use --group-id to add a runner for another group)"; return 0
    fi
    log "$HOST has $existing runner(s); adding one for $where"
  fi

  cleanup_stale_runners

  # ---- 1. get the runner token ----
  log "Step 1: getting a runner token for $where from $GITLAB_HOST"
  local -a target=()
  [[ $RUNNER_TYPE == instance ]] || target=("${RUNNER_TYPE}_id=$TARGET_ID")
  local runner_id token desc="gitlab-runner ${INSTANCE_ID:-$HOST} ($where)"
  gl POST user/runners "runner_type=${RUNNER_TYPE}_type" ${target[@]+"${target[@]}"} \
     "description=$desc" "tag_list=$RUNNER_TAGS" "run_untagged=true" \
    || die "GitLab refused: $GL_ERROR"
  read -r runner_id token < <(python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["id"], d["token"])' <<<"$GL_OUT")
  [[ $token == glrt-* ]] || die "GitLab did not return a runner token"
  log "Got token for runner #$runner_id"

  # ---- 2. pass it to the runner server ----
  # The token goes over SSH stdin, so it never appears in user-data or on a command line.
  log "Step 2: registering $HOST with the token"
  local ok=1
  if (( existing == 0 )); then
    # First runner: the install script (idempotent) also sets concurrency and cleanup.
    scp -q "${SSH_OPTS[@]}" "$SCRIPT_DIR/install-gitlab-runner.sh" "ubuntu@$HOST:"
    ssh "${SSH_OPTS[@]}" "ubuntu@$HOST" \
      "read -r RUNNER_TOKEN && export RUNNER_TOKEN GITLAB_URL=$(printf %q "$GITLAB_URL") \
         RUNNER_NAME=$(printf %q "$desc") CONCURRENT=$(printf %q "${RUNNER_CONCURRENT:-2}") \
       && sudo --preserve-env=RUNNER_TOKEN,GITLAB_URL,RUNNER_NAME,CONCURRENT bash install-gitlab-runner.sh" \
      <<<"$token" || ok=0
  else
    # Extra runner on the same machine: one more [[runners]] entry, same executor settings.
    ssh "${SSH_OPTS[@]}" "ubuntu@$HOST" \
      "read -r T && sudo gitlab-runner register --non-interactive \
         --url $(printf %q "$GITLAB_URL") --token \"\$T\" --name $(printf %q "$desc") \
         --executor docker --docker-image $(printf %q "$DEFAULT_IMAGE") --docker-privileged \
         --docker-volumes /certs/client --docker-volumes /cache" \
      <<<"$token" || ok=0
  fi
  if (( ! ok )); then
    gl DELETE "runners/$runner_id" >/dev/null || true      # don't leave an unused runner in GitLab
    die "Registration failed on $HOST (runner #$runner_id removed from GitLab)"
  fi

  # Record it on the instance, so deleting the instance removes it from GitLab too.
  [[ -z $INSTANCE_ID ]] || aws ec2 create-tags --resources "$INSTANCE_ID" \
    --tags "Key=$tag_key,Value=$runner_id" "Key=GitLabUrl,Value=$GITLAB_URL"
  log "Done: runner #$runner_id is online in GitLab ($where, tags: $RUNNER_TAGS)"
}

do_unregister() {
  [[ -n $INSTANCE_ID ]] || die "--instance-id is required"
  local url id
  local -a ids=()
  url=$(aws ec2 describe-tags --filters "Name=resource-id,Values=$INSTANCE_ID" "Name=key,Values=GitLabUrl" \
    --query 'Tags[0].Value' --output text)
  # GitLabRunner:<type>:<id> tags, plus GitLabRunnerId from older versions of this script
  mapfile -t ids < <(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].Tags[?starts_with(Key, `GitLabRunner`)].Value' --output text \
    | tr '\t' '\n' | grep -E '^[0-9]+$' | sort -u)
  (( ${#ids[@]} )) || { log "No GitLab runner recorded on $INSTANCE_ID"; return 0; }
  [[ $url != None && -n $url ]] || url=${GITLAB_URL:-https://gitlab.com}
  GITLAB_HOST=${url#*://}; GITLAB_HOST=${GITLAB_HOST%%/*}

  local failed=0
  for id in "${ids[@]}"; do
    if gl DELETE "runners/$id" >/dev/null; then
      log "Deleted runner #$id from GitLab"
    elif [[ $GL_ERROR == *404* ]]; then
      log "Runner #$id was already gone from GitLab"
    else
      printf '\033[1;31mERROR:\033[0m Could not delete runner #%s: %s\n' "$id" "$GL_ERROR" >&2; failed=1
    fi
  done
  return $failed
}

ACTION="${1:-}"; [[ $# -gt 0 ]] && shift
HOST="" INSTANCE_ID="" GROUP_OVERRIDE="" TARGET_ID="" GITLAB_HOST="" GL_OUT="" GL_ERROR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)        HOST="${2:?$1 needs a value}";           shift 2 ;;
    --instance-id) INSTANCE_ID="${2:?$1 needs a value}";    shift 2 ;;
    --group-id)    GROUP_OVERRIDE="${2:?$1 needs a value}"; shift 2 ;;
    *)             die "Unknown option: $1" ;;
  esac
done

case $ACTION in
  register)   do_register ;;
  unregister) do_unregister ;;
  *) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0" ;;
esac
