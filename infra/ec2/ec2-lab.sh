#!/usr/bin/env bash
#
# ec2-lab.sh
#
# One menu to create, start, stop, delete and check the lab instances:
#   docker-host    Amazon Linux 2023  (uses create-docker-host.sh)
#   gitlab-runner  Ubuntu 24.04       (uses create-gitlab-runner.sh)
#
# Both instances share one Route53 hosted zone ID; each has its own record name.
# Answers are saved in lab.conf next to this script, so the next run asks only
# to confirm them.
#
# Usage:
#   ./ec2-lab.sh                     interactive menu
#   ./ec2-lab.sh <action> [target]   action: create | start | stop | delete | status | settings | register | sync
#                                    target: docker | runner | all   (asked if omitted)
#
# What each action does:
#   create   Launch the instance (or reuse the existing one) and UPSERT its DNS record
#   start    Start a stopped instance and point its DNS record at the new public IP
#   stop     Remove its DNS record (the IP is released), then stop. The disk is kept.
#   delete   Remove its DNS record, terminate the instance (the disk goes too) and delete its security group
#            (for a Spot instance, its persistent Spot request is cancelled first)
#
# Buying option per machine: DOCKER_MARKET_TYPE / RUNNER_MARKET_TYPE in lab.conf (on-demand | spot).
# It is fixed at launch; to switch, delete the instance and create it again.
#   status   Show state, IP and DNS for both instances
#   sync     Copy the folders in DOCKER_SYNC_DIRS (lab.conf) to ~/<folder> on the Docker host with rsync.
#            Runs by itself after a NEW docker-host is created; run it by hand to push changes.
#            Also writes the shell aliases in DOCKER_ALIASES (lab.conf) for ec2-user, e.g. lab = kind.sh.
#   register Create a runner in GitLab via the API and register gitlab-runner with its token.
#            Default group: GROUP_ID in lab.conf; another group: ./ec2-lab.sh register <group-id>
#            (offered automatically after creating gitlab-runner; see gitlab-runner-register.sh)
#
# Deleting gitlab-runner also deletes its runner in GitLab.
#
set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CONF="$SCRIPT_DIR/lab.conf"

NAMES=(docker-host gitlab-runner)

command -v aws >/dev/null || die "aws CLI not found"

# ---------- settings (lab.conf) ----------
# Empty values fall back to the defaults in create-docker-host.sh / create-gitlab-runner.sh.
ZONE_ID="" DOCKER_RECORD="" RUNNER_RECORD="" ZONE_NAME=""
REGION="" KEY_NAME="" GROUP_ID="" RUNNER_TYPE="" DOCKER_PRIVATE_RECORD="" DEPLOY_KEY=""
CREATE_GROUP=""      # group chosen for the runner being created (empty = GROUP_ID)
DOCKER_INSTANCE_TYPE="" DOCKER_VOLUME_SIZE="" RUNNER_INSTANCE_TYPE="" RUNNER_VOLUME_SIZE=""
DOCKER_MARKET_TYPE="" RUNNER_MARKET_TYPE=""     # on-demand | spot
DOCKER_SYNC_DIRS=""  # laptop folders copied to the Docker host after Create (space separated)
DOCKER_ALIASES=()    # shell aliases for ec2-user on the Docker host, each "name=command"
# shellcheck source=/dev/null
[[ -f $CONF ]] && . "$CONF"
REGION="${REGION:-${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null || true)}}}"
REGION="${REGION:-ap-south-1}"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"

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

save_conf() {
  conf_set ZONE_ID "$ZONE_ID"
  conf_set DOCKER_RECORD "$DOCKER_RECORD"
  conf_set RUNNER_RECORD "$RUNNER_RECORD"
}

# ask VAR "Prompt" [default]
ask() {
  local __reply
  read -rp "$2${3:+ [$3]}: " __reply || { echo; die "No input"; }
  printf -v "$1" '%s' "${__reply:-${3:-}}"
}

# ---------- per-instance mapping ----------
script_for()     { case $1 in docker-host) echo "$SCRIPT_DIR/create-docker-host.sh" ;;   gitlab-runner) echo "$SCRIPT_DIR/create-gitlab-runner.sh" ;; esac; }
record_var_for() { case $1 in docker-host) echo DOCKER_RECORD ;; gitlab-runner) echo RUNNER_RECORD ;; esac; }
other_var_for()  { case $1 in docker-host) echo RUNNER_RECORD ;; gitlab-runner) echo DOCKER_RECORD ;; esac; }
prefix_for()     { case $1 in docker-host) echo docker ;;        gitlab-runner) echo runner ;;        esac; }

# ---------- zone + record names ----------
set_zone() {  # validate a zone ID and remember its domain name
  local id=${1#/hostedzone/} name
  [[ -n $id ]] || { warn "Zone ID cannot be empty"; return 1; }
  name=$(aws route53 get-hosted-zone --id "$id" --query 'HostedZone.Name' --output text 2>/dev/null) \
    || { warn "Hosted zone '$id' not found or not accessible"; return 1; }
  ZONE_ID=$id
  ZONE_NAME=${name%.}
}

ensure_zone() {
  [[ -n $ZONE_ID && -n $ZONE_NAME ]] && return 0
  [[ -n $ZONE_ID ]] && set_zone "$ZONE_ID" && return 0
  local id
  while true; do
    ask id "Route53 hosted zone ID (shared by all instances)"
    set_zone "$id" && break
  done
  save_conf
  log "Using zone $ZONE_ID ($ZONE_NAME)"
}

# ensure_record <name> [ask]  ("ask" re-prompts even if a value is saved)
ensure_record() {
  local name=$1 var other cur fq
  var=$(record_var_for "$name")
  other=$(other_var_for "$name")
  cur=${!var}
  [[ -n $cur && ${2:-} != ask ]] && return 0
  while true; do
    ask fq "DNS record for $name" "${cur:-$(prefix_for "$name").$ZONE_NAME}"
    fq=${fq%.}
    fq=${fq,,}
    if [[ $fq != "$ZONE_NAME" && $fq != *".$ZONE_NAME" ]]; then
      warn "$fq is not inside zone $ZONE_NAME"; continue
    fi
    if [[ $fq == "${!other}" ]]; then
      warn "$fq is already used by the other instance"; continue
    fi
    break
  done
  printf -v "$var" '%s' "$fq"
  save_conf
}

# ---------- instance lookup ----------
# load_instance <name>: sets I_ID I_STATE I_TYPE I_IP I_VPC I_PIP I_MARKET I_SPOT_REQ, returns 1 if none exists
load_instance() {
  I_ID="" I_STATE="" I_TYPE="" I_IP="" I_VPC="" I_PIP="" I_MARKET="" I_SPOT_REQ=""
  local out
  out=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=$1" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].[InstanceId,State.Name,InstanceType,PublicIpAddress,VpcId,PrivateIpAddress,InstanceLifecycle,SpotInstanceRequestId]' \
    --output text)
  [[ -n $out ]] || return 1
  (( $(wc -l <<<"$out") == 1 )) || die "More than one instance is tagged Name=$1; clean up duplicates in the console"
  read -r I_ID I_STATE I_TYPE I_IP I_VPC I_PIP I_MARKET I_SPOT_REQ <<<"$out"
  [[ $I_IP == None ]] && I_IP=""
  [[ $I_MARKET == spot ]] || I_MARKET=on-demand
  [[ $I_SPOT_REQ == None ]] && I_SPOT_REQ=""
  return 0
}

# ---------- DNS ----------
dns_values() {  # fqdn -> its A record values (space separated), empty if none
  aws route53 list-resource-record-sets --hosted-zone-id "$ZONE_ID" \
    --query "ResourceRecordSets[?Name=='${1%.}.' && Type=='A' && ResourceRecords].ResourceRecords[].Value" \
    --output text | tr '\t' ' '
}

# delete_record <fqdn> [expected-ip]: delete the A record; skip it if it points somewhere else
delete_record() {
  local fq="${1%.}." expect=${2:-} ttl values rrs="" v
  read -r ttl values < <(aws route53 list-resource-record-sets --hosted-zone-id "$ZONE_ID" \
    --query "ResourceRecordSets[?Name=='$fq' && Type=='A' && ResourceRecords] | [0].[TTL, join(',', ResourceRecords[].Value)]" \
    --output text) || true
  [[ ${ttl:-} =~ ^[0-9]+$ ]] || return 0          # no such record
  if [[ -n $expect && $values != "$expect" ]]; then
    warn "Leaving ${fq%.} alone: it points to $values, not $expect"
    return 0
  fi
  IFS=',' read -r -a vals <<<"$values"
  for v in "${vals[@]}"; do rrs+="${rrs:+,}{\"Value\":\"$v\"}"; done
  aws route53 change-resource-record-sets --hosted-zone-id "$ZONE_ID" --change-batch \
    "{\"Changes\":[{\"Action\":\"DELETE\",\"ResourceRecordSet\":{\"Name\":\"$fq\",\"Type\":\"A\",\"TTL\":$ttl,\"ResourceRecords\":[$rrs]}}]}" \
    >/dev/null
  log "Removed DNS record ${fq%.} -> $values"
}

# remove_dns <name>: drop the saved record and any single-value A record pointing at the instance's IP
remove_dns() {
  local name=$1 var fq
  var=$(record_var_for "$name")
  if [[ -n $I_IP ]]; then
    for fq in $(aws route53 list-resource-record-sets --hosted-zone-id "$ZONE_ID" \
        --query "ResourceRecordSets[?Type=='A' && ResourceRecords && length(ResourceRecords)==\`1\` && ResourceRecords[0].Value=='$I_IP'].Name" \
        --output text); do
      delete_record "$fq" "$I_IP"
    done
  fi
  [[ -n ${!var} ]] && delete_record "${!var}" "$I_IP"
  return 0
}

# ---------- actions ----------
# user_data_for <name>: the install script, plus DEPLOY_PUBKEY for the Docker host when a deploy key exists
user_data_for() {
  local src; src=$(install_for "$1")
  if [[ $1 == docker-host && -n $DEPLOY_KEY && -f $DEPLOY_KEY.pub ]]; then
    local tmp; tmp=$(mktemp)
    { head -n 1 "$src"; printf 'DEPLOY_PUBKEY=%q\n' "$(<"$DEPLOY_KEY.pub")"; tail -n +2 "$src"; } > "$tmp"
    echo "$tmp"
  else
    echo "$src"
  fi
}

install_for() { case $1 in docker-host) echo "$SCRIPT_DIR/install-docker.sh" ;; gitlab-runner) echo "$SCRIPT_DIR/install-gitlab-runner.sh" ;; esac; }

run_create_script() {  # run_create_script <name> [extra args]: launch or start the instance, UPSERT DNS
  local name=$1 var prefix itype vsize; shift
  var=$(record_var_for "$name")
  # Per-machine settings from lab.conf: DOCKER_* for docker-host, RUNNER_* for gitlab-runner
  prefix=$(case $name in docker-host) echo DOCKER ;; gitlab-runner) echo RUNNER ;; esac)
  itype="${prefix}_INSTANCE_TYPE"; vsize="${prefix}_VOLUME_SIZE"; local market="${prefix}_MARKET_TYPE"
  local -a opts=(--region "$REGION")
  [[ -n $KEY_NAME ]]  && opts+=(--key-name "$KEY_NAME")
  [[ -n ${!itype} ]]  && opts+=(--instance-type "${!itype}")
  [[ -n ${!vsize} ]]  && opts+=(--volume-size "${!vsize}")
  [[ -n ${!market} ]] && opts+=(--market "${!market}")
  [[ $name == docker-host && -n $DOCKER_PRIVATE_RECORD ]] && opts+=(--private-record-name "$DOCKER_PRIVATE_RECORD")
  if ! "$(script_for "$name")" --zone-id "$ZONE_ID" --record-name "${!var}" "${opts[@]}" "$@"; then
    warn "$name: $(basename "$(script_for "$name")") failed"
  fi
}

do_create() {
  local name=$1
  if load_instance "$name"; then
    log "$name already exists ($I_ID, $I_STATE); reusing it and refreshing DNS"
    run_create_script "$name"
  else
    # The install script runs as root at first boot (progress: /var/log/cloud-init-output.log).
    log "Creating $name (installs via $(basename "$(install_for "$name")") at first boot)"
    local ud; ud=$(user_data_for "$name")
    run_create_script "$name" --user-data "$ud"
    [[ $ud == "$(install_for "$name")" ]] || rm -f "$ud"
    # A new instance has an empty disk: push the app folders from this laptop.
    if [[ $name == docker-host ]]; then do_sync; fi
    # Fetch a runner token from GitLab and register the new machine with it.
    if [[ $name == gitlab-runner ]]; then do_register_runner "$CREATE_GROUP"; fi
  fi
}

# ---------- copy app folders to the Docker host ----------
# The server can't pull from this laptop (no git), so the laptop pushes with rsync over SSH.
# Each folder in DOCKER_SYNC_DIRS lands in ~/<folder name> for ec2-user, .env files included.
# --delete makes the server copy match the laptop exactly (files removed here go there too).
# Build outputs are skipped: the images are built on the server.
SYNC_EXCLUDES=(--exclude node_modules --exclude dist --exclude target --exclude .git)

do_sync() {
  [[ -n $DOCKER_SYNC_DIRS || ${#DOCKER_ALIASES[@]} -gt 0 ]] \
    || { log "DOCKER_SYNC_DIRS and DOCKER_ALIASES are empty in lab.conf: nothing to do"; return 0; }
  command -v rsync >/dev/null || { warn "rsync not installed on this laptop (sudo apt install rsync)"; return 0; }
  load_instance docker-host || { warn "docker-host: no instance found. Create it first."; return 0; }
  [[ $I_STATE == running && -n $I_IP ]] || { warn "docker-host is $I_STATE; start it first"; return 0; }

  # By IP, not DNS: a freshly created name may still be negatively cached here.
  # accept-new: trust the host key of a brand-new instance, but refuse a CHANGED key.
  local target="ec2-user@$I_IP" i dir
  local -a ssh_opts=(-o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new)

  # Right after launch sshd isn't up yet: wait up to 5 minutes.
  log "Waiting for SSH on docker-host ($I_IP)"
  for i in $(seq 1 30); do
    ssh "${ssh_opts[@]}" "$target" true 2>/dev/null && break
    (( i == 30 )) && { warn "docker-host: SSH not reachable after 5 minutes. Retry later: ./ec2-lab.sh sync"; return 0; }
    sleep 10
  done

  for dir in $DOCKER_SYNC_DIRS; do
    dir=${dir%/}
    if [[ ! -d $dir ]]; then warn "Skipping $dir: not a folder on this laptop"; continue; fi
    log "Copying $dir -> docker-host:~/$(basename "$dir")/"
    # trailing slash on the source = copy the folder's CONTENTS into ~/<name>/
    if rsync -a --delete "${SYNC_EXCLUDES[@]}" -e "ssh ${ssh_opts[*]}" "$dir/" "$target:~/$(basename "$dir")/"; then
      log "  done ($(find "$dir" -type f -not -path '*/node_modules/*' -not -path '*/dist/*' -not -path '*/target/*' -not -path '*/.git/*' | wc -l) files)"
    else
      warn "  rsync of $dir failed. Retry: ./ec2-lab.sh sync"
    fi
  done

  sync_aliases "$target" "${ssh_opts[@]}"
}

# sync_aliases <user@host> <ssh options...>: write DOCKER_ALIASES to ~/.bashrc.d/ec2-lab.sh.
# Amazon Linux's default ~/.bashrc loads every file in ~/.bashrc.d at login, so ~/.bashrc itself
# is never edited. The file is rewritten on every sync: lab.conf is the single source of truth.
sync_aliases() {
  local target=$1 a name cmd body; shift
  (( ${#DOCKER_ALIASES[@]} )) || return 0
  body="# Written by ec2-lab.sh sync from DOCKER_ALIASES in lab.conf. Local edits are overwritten."$'\n'
  for a in "${DOCKER_ALIASES[@]}"; do
    name=${a%%=*} cmd=${a#*=}
    if [[ ! $name =~ ^[A-Za-z_][A-Za-z0-9_-]*$ || $a != *=* || $cmd == *"'"* ]]; then
      warn "Skipping alias '$a' (use name=command, no single quotes in the command)"; continue
    fi
    body+="alias $name='$cmd'"$'\n'      # single quotes: ~ is expanded when the alias runs
  done
  if ssh "$@" "$target" 'mkdir -p ~/.bashrc.d && cat > ~/.bashrc.d/ec2-lab.sh' <<<"$body"; then
    log "Aliases on docker-host (next login): $(printf '%s ' "${DOCKER_ALIASES[@]%%=*}")"
  else
    warn "Could not write the aliases. Retry: ./ec2-lab.sh sync"
  fi
}

# Create a runner in GitLab via the API and register the instance with its token.
# do_register_runner [group-id]: no argument = default group (GROUP_ID in lab.conf)
do_register_runner() {
  local gid=${1:-}
  load_instance gitlab-runner || { warn "gitlab-runner: no instance found. Create it first."; return 0; }
  [[ $I_STATE == running && -n $I_IP ]] || { warn "gitlab-runner is $I_STATE; start it first"; return 0; }
  # SSH by IP: a freshly created DNS name may still be negatively cached locally.
  "$SCRIPT_DIR/gitlab-runner-register.sh" register --host "$I_IP" --instance-id "$I_ID" ${gid:+--group-id "$gid"} \
    || warn "Runner registration failed. Retry with menu option 'Register GitLab runner'."
}

# Which group the new runner machine registers in. Enter = GROUP_ID from lab.conf;
# another ID = that group for this runner only. If GROUP_ID is empty, ask and save it.
ask_create_group() {
  local gid=""
  CREATE_GROUP=""
  [[ ${RUNNER_TYPE:-group} == group ]] || return 0      # project/instance runners: no group
  if [[ -n $GROUP_ID ]]; then
    ask gid "GitLab group ID for the new runner" "$GROUP_ID"
    [[ $gid == "$GROUP_ID" ]] || CREATE_GROUP=$gid
    [[ -z $CREATE_GROUP ]] || log "This runner goes to group $CREATE_GROUP (default stays $GROUP_ID)"
  else
    while [[ -z $gid ]]; do ask gid "GitLab group ID for the new runner (no default in lab.conf yet)"; done
    GROUP_ID=$gid
    conf_set GROUP_ID "$GROUP_ID"
    log "Saved GROUP_ID=$GROUP_ID in lab.conf as your default group"
  fi
}

ask_register() {  # menu option 7: default group, or another one for this run
  local gid
  ask gid "Group ID (Enter = default${GROUP_ID:+ $GROUP_ID} from lab.conf, or another group's ID)"
  do_register_runner "$gid"
}

do_start() {
  local name=$1
  load_instance "$name" || { warn "$name: no instance found. Use Create."; return 0; }
  ensure_record "$name"
  log "Starting $name ($I_ID, currently $I_STATE)"
  run_create_script "$name"
}

do_stop() {
  local name=$1
  load_instance "$name" || { warn "$name: no instance found"; return 0; }
  case $I_STATE in
    stopped)  log "$name ($I_ID) is already stopped"; return 0 ;;
    stopping) ;;
    pending|running)
      [[ $I_STATE == pending ]] && aws ec2 wait instance-running --instance-ids "$I_ID"
      load_instance "$name"                     # refresh the public IP
      remove_dns "$name"
      log "Stopping $name ($I_ID)"
      aws ec2 stop-instances --instance-ids "$I_ID" >/dev/null ;;
  esac
  aws ec2 wait instance-stopped --instance-ids "$I_ID"
  log "$name is stopped (its disk is kept, so you still pay for EBS storage)"
}

do_delete() {
  local name=$1 confirm sg i
  load_instance "$name" || { warn "$name: no instance found"; return 0; }
  echo
  echo "  This TERMINATES $name ($I_ID, $I_TYPE $I_MARKET, $I_STATE${I_IP:+, $I_IP})."
  echo "  Its disk, DNS record and security group ${name}-sg are deleted too. This cannot be undone."
  ask confirm "  Type '$name' to confirm"
  [[ $confirm == "$name" ]] || { log "Skipped $name"; return 0; }

  if [[ $name == gitlab-runner ]]; then
    "$SCRIPT_DIR/gitlab-runner-register.sh" unregister --instance-id "$I_ID" \
      || warn "Could not remove the runner from GitLab; delete it under Settings > CI/CD > Runners"
  fi
  remove_dns "$name"
  if [[ $name == docker-host && -n $DOCKER_PRIVATE_RECORD ]]; then
    delete_record "$DOCKER_PRIVATE_RECORD" "$I_PIP"
  fi
  # A recreated instance reuses the DNS name with a new host key; forget the old one.
  local rvar; rvar=$(record_var_for "$name")
  if [[ -n ${!rvar} && -f ~/.ssh/known_hosts ]]; then
    ssh-keygen -R "${!rvar}" >/dev/null 2>&1 || true
    [[ -n $I_IP ]] && { ssh-keygen -R "$I_IP" >/dev/null 2>&1 || true; }
  fi
  # A persistent Spot request would launch a replacement after terminate: cancel it first.
  if [[ -n $I_SPOT_REQ ]]; then
    aws ec2 cancel-spot-instance-requests --spot-instance-request-ids "$I_SPOT_REQ" >/dev/null
    log "Cancelled Spot request $I_SPOT_REQ"
  fi
  log "Terminating $I_ID"
  aws ec2 terminate-instances --instance-ids "$I_ID" >/dev/null
  aws ec2 wait instance-terminated --instance-ids "$I_ID"
  log "$name terminated"

  sg=$(aws ec2 describe-security-groups \
    --filters "Name=vpc-id,Values=$I_VPC" "Name=group-name,Values=${name}-sg" \
    --query 'SecurityGroups[0].GroupId' --output text)
  if [[ $sg != None ]]; then
    # AWS won't delete a group that another group's rule points to (e.g. runner -> Docker host SSH).
    local ref
    for ref in $(aws ec2 describe-security-groups --filters "Name=ip-permission.group-id,Values=$sg" \
                   --query 'SecurityGroups[].GroupId' --output text); do
      aws ec2 revoke-security-group-ingress --group-id "$ref" --protocol tcp --port 22 --source-group "$sg" >/dev/null 2>&1 \
        && log "Removed SSH rule for ${name}-sg from $ref"
    done
    for i in 1 2 3 4 5 6; do                    # the network interface can take a moment to detach
      if aws ec2 delete-security-group --group-id "$sg" 2>/dev/null; then
        log "Deleted security group ${name}-sg ($sg)"; break
      fi
      (( i == 6 )) && warn "Could not delete ${name}-sg ($sg); it may still be in use. Delete it later."
      sleep 10
    done
  fi
}

do_status() {
  local name var rec dns
  echo
  printf '%-14s %-9s %-20s %-11s %-10s %-15s %s\n' NAME STATE INSTANCE TYPE MARKET PUBLIC-IP DNS
  for name in "${NAMES[@]}"; do
    var=$(record_var_for "$name")
    rec=${!var}
    load_instance "$name" || I_STATE="none"
    dns="-"
    if [[ -n $rec && -n $ZONE_ID ]]; then
      dns="$rec -> $(dns_values "$rec")"
      [[ $dns == *"-> " ]] && dns="$rec (no record)"
    fi
    printf '%-14s %-9s %-20s %-11s %-10s %-15s %s\n' "$name" "$I_STATE" "${I_ID:--}" "${I_TYPE:--}" "${I_MARKET:--}" "${I_IP:--}" "$dns"
  done
}

do_settings() {
  local id name
  ask id "Route53 hosted zone ID (shared by all instances)" "$ZONE_ID"
  set_zone "$id" || return 0
  save_conf
  for name in "${NAMES[@]}"; do ensure_record "$name" ask; done
  log "Saved to $CONF"
}

run_action() {
  local action=$1 t; shift
  case $action in
    create) ensure_zone
            for t; do ensure_record "$t" ask; done   # collect all answers before the slow part
            for t; do
              if [[ $t == gitlab-runner ]] && ! load_instance gitlab-runner; then ask_create_group; fi
            done
            for t; do do_create "$t"; done ;;
    start)  ensure_zone; for t; do do_start  "$t"; done ;;
    stop)   ensure_zone; for t; do do_stop   "$t"; done ;;
    delete) ensure_zone; for t; do do_delete "$t"; done ;;
  esac
}

# ---------- target selection ----------
parse_target() {  # sets TARGETS
  case ${1,,} in
    1|docker|docker-host)            TARGETS=(docker-host) ;;
    2|runner|gitlab|gitlab-runner)   TARGETS=(gitlab-runner) ;;
    3|all|both)                      TARGETS=("${NAMES[@]}") ;;
    *) warn "Unknown target '$1' (docker | runner | all)"; return 1 ;;
  esac
}

# eligible <action> <state>: can this action apply to an instance in this state?
eligible() {
  case $1 in
    create) [[ $2 == none ]] ;;
    start)  [[ $2 == stopped || $2 == stopping ]] ;;
    stop)   [[ $2 == running || $2 == pending ]] ;;
    delete) [[ $2 != none ]] ;;
  esac
}

# pick_targets <action>: list instances with their state, let the user choose
# the ones the action applies to (e.g. "1", "1 2", "a"). Sets TARGETS.
pick_targets() {
  local action=$1 name rec var state n=0 choice c
  local -a options=()
  echo
  printf '     %-14s %-9s %-20s %-15s %s\n' NAME STATE INSTANCE PUBLIC-IP DNS
  for name in "${NAMES[@]}"; do
    var=$(record_var_for "$name"); rec=${!var:--}
    load_instance "$name" || I_STATE="none"
    state=$I_STATE
    if eligible "$action" "$state"; then
      options+=("$name"); n=$((n + 1))
      printf '  %d) %-14s %-9s %-20s %-15s %s\n' "$n" "$name" "$state" "${I_ID:--}" "${I_IP:--}" "$rec"
    else
      printf '  -  %-14s %-9s %-20s %-15s %s\n' "$name" "$state" "${I_ID:--}" "${I_IP:--}" "$rec"
    fi
  done

  if (( n == 0 )); then
    case $action in
      create) log "Nothing to create: both instances already exist (use Start for a stopped one)" ;;
      start)  log "Nothing to start: no instance is stopped" ;;
      stop)   log "Nothing to stop: no instance is running" ;;
      delete) log "Nothing to delete: no instances exist" ;;
    esac
    return 1
  fi
  (( n > 1 )) && echo "  a) all of the above"
  echo "  b) back"

  while true; do
    ask choice "Choose what to $action (e.g. 1, '1 2', a)"
    TARGETS=()
    case ${choice,,} in
      b|back|"") return 1 ;;
      a|all)     (( n > 1 )) && { TARGETS=("${options[@]}"); return 0; } ;;
      *)
        for c in ${choice//,/ }; do
          if [[ $c =~ ^[0-9]+$ ]] && (( c >= 1 && c <= n )); then
            [[ " ${TARGETS[*]} " == *" ${options[c-1]} "* ]] || TARGETS+=("${options[c-1]}")
          else
            TARGETS=(); break
          fi
        done
        (( ${#TARGETS[@]} )) && return 0 ;;
    esac
    warn "Invalid choice '$choice'"
  done
}

menu() {
  local choice action
  while true; do
    echo
    echo "EC2 lab | region $REGION | zone ${ZONE_NAME:-${ZONE_ID:-not set}}"
    echo "  1) Create"
    echo "  2) Start"
    echo "  3) Stop"
    echo "  4) Delete"
    echo "  5) Status"
    echo "  6) Settings (zone ID, record names)"
    echo "  7) Register GitLab runner"
    echo "  8) Sync app folders to docker-host (DOCKER_SYNC_DIRS)"
    echo "  q) Quit"
    ask choice "Choose"
    case ${choice,,} in
      7|register) ask_register; continue ;;
      8|sync)     do_sync; continue ;;
      1|create) action=create ;;
      2|start)  action=start ;;
      3|stop)   action=stop ;;
      4|delete) action=delete ;;
      5|status) do_status; continue ;;
      6|settings) do_settings; continue ;;
      q|quit|exit) exit 0 ;;
      *) warn "Unknown choice '$choice'"; continue ;;
    esac
    pick_targets "$action" || continue
    run_action "$action" "${TARGETS[@]}"
  done
}

# ---------- main ----------
aws sts get-caller-identity >/dev/null 2>&1 || die "AWS credentials are not configured"
[[ -n $ZONE_ID ]] && { set_zone "$ZONE_ID" || true; }

if (( $# == 0 )); then
  menu
fi

case $1 in
  -h|--help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
  status)    do_status ;;
  settings)  do_settings ;;
  register)  do_register_runner "${2:-}" ;;   # ./ec2-lab.sh register [group-id]
  sync)      do_sync ;;
  create|start|stop|delete)
    if [[ -n ${2:-} ]]; then parse_target "$2" || exit 1; else pick_targets "$1" || exit 0; fi
    run_action "$1" "${TARGETS[@]}" ;;
  *) die "Unknown action '$1' (create | start | stop | delete | status | settings | register | sync)" ;;
esac
