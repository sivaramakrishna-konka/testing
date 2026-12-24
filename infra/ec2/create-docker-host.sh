#!/usr/bin/env bash
#
# create-docker-host.sh
#
# Launches an Amazon Linux 2023 EC2 instance to act as the Docker deploy host,
# then UPSERTs a Route53 A record pointing at its public IP.
#
# Safe to re-run: if an instance with the same Name tag already exists it is
# reused (started if stopped) and only the DNS record is refreshed. Re-run it
# after a stop/start, because a non-Elastic public IP changes.
#
# Settings: built-in defaults < lab.conf (if present) < command-line flags.
#
# Example:
#   ./create-docker-host.sh --zone-id Z0123456789ABC \
#       --record-name docker.example.com
#
set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

command -v aws  >/dev/null || die "aws CLI not found"
command -v curl >/dev/null || die "curl not found"

# ---------- defaults ----------
NAME="docker-host"
ROLE_TAG="docker-host"
MARKET_TYPE="on-demand"           # on-demand | spot
INGRESS="restricted"              # restricted (SSH from your IP only) | all (every port from anywhere)
INSTANCE_TYPE="t3a.medium"
VOLUME_SIZE=30
TTL=60
ROOT_DEVICE="/dev/xvda"           # Amazon Linux root device name
SSH_USER="ec2-user"
OPEN_PORTS=(80 443)               # app ports open to the world
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null || true)}}"
REGION="${REGION:-ap-south-1}"
KEY_NAME="konka"                # EC2 key pair (imported from ~/.ssh/id_ed25519)
ZONE_ID="" RECORD_NAME="" SUBNET_ID="" SSH_CIDR="" USER_DATA="" PRIVATE_RECORD=""

# ---------- lab.conf (optional) ----------
# Values in lab.conf (next to this script) override the defaults above,
# and command-line flags override lab.conf.
LAB_CONF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lab.conf"
lab_set() {  # lab_set VAR KEY: set VAR from lab.conf KEY when it has a value
  [[ -f $LAB_CONF ]] || return 0
  local v
  v=$( set +eu; . "$LAB_CONF" >/dev/null 2>&1; printf '%s' "${!2:-}" )
  [[ -z $v ]] || printf -v "$1" '%s' "$v"
}
lab_set REGION        REGION
lab_set KEY_NAME      KEY_NAME
lab_set ZONE_ID       ZONE_ID
lab_set RECORD_NAME   DOCKER_RECORD
lab_set INSTANCE_TYPE DOCKER_INSTANCE_TYPE
lab_set VOLUME_SIZE   DOCKER_VOLUME_SIZE
lab_set MARKET_TYPE   DOCKER_MARKET_TYPE
lab_set INGRESS       INGRESS
lab_set PRIVATE_RECORD DOCKER_PRIVATE_RECORD

usage() {
  cat <<EOF
Usage: $(basename "$0") [--zone-id ID] [--record-name FQDN] [options]

Required (unless set in lab.conf as ZONE_ID / DOCKER_RECORD):
  --zone-id ID          Route53 hosted zone ID (current: ${ZONE_ID:-none})
  --record-name FQDN    DNS name to create, inside that zone (current: ${RECORD_NAME:-none})

Options:
  --key-name NAME       EC2 key pair for SSH (default: $KEY_NAME)
  --region REGION       AWS region (default: $REGION)
  --instance-type TYPE  Instance type (default: $INSTANCE_TYPE; Graviton types like t4g work too)
  --name NAME           Name tag, also used to find an existing instance (default: $NAME)
  --market TYPE         on-demand or spot (default: $MARKET_TYPE). Spot is a persistent request
                        that stops on interruption; delete cancels the request.
  --volume-size GB      Root volume size in GB (default: $VOLUME_SIZE)
  --subnet-id ID        Subnet to launch in (default: default VPC, first default subnet)
  --ingress MODE        restricted or all (default: $INGRESS). all = every port, every protocol,
                        from anywhere (lab only)
  --ssh-cidr CIDR       CIDR allowed to SSH (default: your current public IP/32)
  --ttl SECONDS         DNS record TTL (default: $TTL)
  --user-data FILE      Script to run at first boot (e.g. install-docker.sh)
  --private-record-name FQDN  Also point this name at the private IP, for CI deploys (current: ${PRIVATE_RECORD:-none})
  -h, --help            Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --zone-id)       ZONE_ID="${2:?$1 needs a value}";       shift 2 ;;
    --record-name)   RECORD_NAME="${2:?$1 needs a value}";   shift 2 ;;
    --key-name)      KEY_NAME="${2:?$1 needs a value}";      shift 2 ;;
    --region)        REGION="${2:?$1 needs a value}";        shift 2 ;;
    --instance-type) INSTANCE_TYPE="${2:?$1 needs a value}"; shift 2 ;;
    --name)          NAME="${2:?$1 needs a value}";          shift 2 ;;
    --market)        MARKET_TYPE="${2:?$1 needs a value}";   shift 2 ;;
    --volume-size)   VOLUME_SIZE="${2:?$1 needs a value}";   shift 2 ;;
    --subnet-id)     SUBNET_ID="${2:?$1 needs a value}";     shift 2 ;;
    --ingress)       INGRESS="${2:?$1 needs a value}";       shift 2 ;;
    --ssh-cidr)      SSH_CIDR="${2:?$1 needs a value}";      shift 2 ;;
    --ttl)           TTL="${2:?$1 needs a value}";           shift 2 ;;
    --user-data)     USER_DATA="${2:?$1 needs a value}";     shift 2 ;;
    --private-record-name) PRIVATE_RECORD="${2:?$1 needs a value}"; shift 2 ;;
    -h|--help)       usage; exit 0 ;;
    *)               die "Unknown option: $1 (see --help)" ;;
  esac
done

[[ -n $ZONE_ID && -n $RECORD_NAME ]] || { usage; die "--zone-id and --record-name are required (or set ZONE_ID and DOCKER_RECORD in lab.conf)"; }
[[ -z $USER_DATA || -f $USER_DATA ]] || die "User-data file not found: $USER_DATA"
MARKET_TYPE="${MARKET_TYPE,,}"
INGRESS="${INGRESS,,}"
[[ $INGRESS == restricted || $INGRESS == all ]] || die "--ingress must be restricted or all (got '$INGRESS')"
[[ $MARKET_TYPE == on-demand || $MARKET_TYPE == spot ]] || die "--market must be on-demand or spot (got '$MARKET_TYPE')"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
ZONE_ID="${ZONE_ID#/hostedzone/}"
RECORD_NAME="${RECORD_NAME%.}"

# Graviton (arm64) instance families have a 'g' right after the generation number: t4g, m7g, c7gn...
ARCH="x86_64"
[[ $INSTANCE_TYPE =~ ^[a-z]+[0-9]+g ]] && ARCH="arm64"
AMI_PARAM="/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-${ARCH}"

# ---------- pre-flight checks ----------
log "Checking AWS credentials (region: $REGION)"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text) || die "AWS credentials are not configured"

log "Checking hosted zone $ZONE_ID"
ZONE_NAME=$(aws route53 get-hosted-zone --id "$ZONE_ID" --query 'HostedZone.Name' --output text) \
  || die "Hosted zone $ZONE_ID not found or not accessible"
ZONE_NAME="${ZONE_NAME%.}"
[[ $RECORD_NAME == "$ZONE_NAME" || $RECORD_NAME == *".$ZONE_NAME" ]] \
  || die "$RECORD_NAME is not inside hosted zone $ZONE_NAME"

aws ec2 describe-key-pairs --key-names "$KEY_NAME" >/dev/null 2>&1 \
  || die "Key pair '$KEY_NAME' not found in $REGION"

# ---------- find or launch the instance ----------
FOUND=$(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=$NAME" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text)
COUNT=$(wc -w <<<"$FOUND")
(( COUNT <= 1 )) || die "Found $COUNT instances tagged Name=$NAME ($FOUND). Pass a unique --name."

if (( COUNT == 1 )); then
  INSTANCE_ID="$FOUND"
  STATE=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].State.Name' --output text)
  log "Reusing existing instance $INSTANCE_ID (state: $STATE)"
  LIFECYCLE=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].InstanceLifecycle' --output text)
  [[ $LIFECYCLE == spot ]] || LIFECYCLE=on-demand
  [[ $LIFECYCLE == "$MARKET_TYPE" ]] \
    || warn "This instance is $LIFECYCLE; the market type is fixed at launch, so delete and create it to switch to $MARKET_TYPE"
  MARKET_TYPE=$LIFECYCLE              # report what is actually running
  [[ -z $USER_DATA ]] || warn "--user-data is ignored for an existing instance"
  if [[ $STATE == stopping ]]; then
    aws ec2 wait instance-stopped --instance-ids "$INSTANCE_ID"
    STATE=stopped
  fi
  if [[ $STATE == stopped ]]; then
    log "Starting $INSTANCE_ID"
    aws ec2 start-instances --instance-ids "$INSTANCE_ID" >/dev/null
  fi
else
  # Network: given subnet, or a default subnet in the default VPC
  if [[ -n $SUBNET_ID ]]; then
    VPC_ID=$(aws ec2 describe-subnets --subnet-ids "$SUBNET_ID" --query 'Subnets[0].VpcId' --output text) \
      || die "Subnet $SUBNET_ID not found"
  else
    VPC_ID=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)
    [[ $VPC_ID != None ]] || die "No default VPC in $REGION; pass --subnet-id"
    SUBNET_ID=$(aws ec2 describe-subnets \
      --filters "Name=vpc-id,Values=$VPC_ID" Name=default-for-az,Values=true \
      --query 'Subnets[0].SubnetId' --output text)
    [[ $SUBNET_ID != None ]] || die "No default subnet in $VPC_ID; pass --subnet-id"
  fi
  log "Using VPC $VPC_ID, subnet $SUBNET_ID"

  if [[ $INGRESS == restricted && -z $SSH_CIDR ]]; then
    MY_IP=$(curl -fsS --max-time 5 https://checkip.amazonaws.com | tr -d '[:space:]') \
      || die "Could not detect your public IP; pass --ssh-cidr"
    SSH_CIDR="$MY_IP/32"
  fi

  # Security group: reuse by name, else create. Rules are added idempotently.
  SG_NAME="${NAME}-sg"
  SG_ID=$(aws ec2 describe-security-groups \
    --filters "Name=vpc-id,Values=$VPC_ID" "Name=group-name,Values=$SG_NAME" \
    --query 'SecurityGroups[0].GroupId' --output text)
  if [[ $SG_ID == None ]]; then
    log "Creating security group $SG_NAME"
    [[ $INGRESS == all ]] && SG_DESC="$NAME: ALL traffic from anywhere (lab)"
    SG_ID=$(aws ec2 create-security-group --group-name "$SG_NAME" --vpc-id "$VPC_ID" \
      --description "${SG_DESC:-$NAME: SSH from admin, ${OPEN_PORTS[*]} from anywhere}" \
      --tag-specifications "ResourceType=security-group,Tags=[{Key=Name,Value=$SG_NAME}]" \
      --query GroupId --output text)
  else
    log "Reusing security group $SG_NAME ($SG_ID)"
  fi

  allow() {  # port cidr
    local out
    if ! out=$(aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
                 --protocol tcp --port "$1" --cidr "$2" 2>&1); then
      grep -q 'InvalidPermission.Duplicate' <<<"$out" || die "$out"
    fi
  }
  allow_all() {  # every protocol and port from anywhere (INGRESS=all)
    local out
    if ! out=$(aws ec2 authorize-security-group-ingress --group-id "$SG_ID" --ip-permissions \
                 'IpProtocol=-1,IpRanges=[{CidrIp=0.0.0.0/0,Description=all-traffic-lab}]' 2>&1); then
      grep -q 'InvalidPermission.Duplicate' <<<"$out" || die "$out"
    fi
  }
  if [[ $INGRESS == all ]]; then
    allow_all
    warn "Ingress: ALL traffic from 0.0.0.0/0 (INGRESS=all). Any port a container publishes is public."
  else
    allow 22 "$SSH_CIDR"
    for port in "${OPEN_PORTS[@]}"; do allow "$port" 0.0.0.0/0; done
    log "Ingress: 22 from $SSH_CIDR, ${OPEN_PORTS[*]} from 0.0.0.0/0"
  fi

  log "Launching $INSTANCE_TYPE $MARKET_TYPE ($ARCH, Amazon Linux 2023)"
  RUN_ARGS=(
    --image-id "resolve:ssm:$AMI_PARAM"
    --instance-type "$INSTANCE_TYPE"
    --key-name "$KEY_NAME"
    --network-interfaces "DeviceIndex=0,SubnetId=$SUBNET_ID,Groups=$SG_ID,AssociatePublicIpAddress=true"
    --block-device-mappings "DeviceName=$ROOT_DEVICE,Ebs={VolumeSize=$VOLUME_SIZE,VolumeType=gp3,Encrypted=true,DeleteOnTermination=true}"
    --metadata-options "HttpTokens=required,HttpEndpoint=enabled"
    --tag-specifications
      "ResourceType=instance,Tags=[{Key=Name,Value=$NAME},{Key=Role,Value=$ROLE_TAG}]"
      "ResourceType=volume,Tags=[{Key=Name,Value=$NAME}]"
    --query 'Instances[0].InstanceId' --output text
  )
  [[ -n $USER_DATA ]] && RUN_ARGS+=(--user-data "file://$USER_DATA")
  # Spot: persistent request + stop on interruption, so the lab's stop/start keeps working.
  # No max price: you pay the current Spot price, never more than On-Demand.
  [[ $MARKET_TYPE == spot ]] && RUN_ARGS+=(--instance-market-options
    'MarketType=spot,SpotOptions={SpotInstanceType=persistent,InstanceInterruptionBehavior=stop}')
  INSTANCE_ID=$(aws ec2 run-instances "${RUN_ARGS[@]}") || {
    [[ $MARKET_TYPE == spot ]] && warn "Spot launch failed (no capacity or Spot vCPU quota?). Try another --instance-type or --market on-demand."
    die "run-instances failed"
  }
  log "Launched $INSTANCE_ID"
fi

log "Waiting for $INSTANCE_ID to be running"
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"
PUBLIC_IP=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
[[ $PUBLIC_IP != None && -n $PUBLIC_IP ]] || die "$INSTANCE_ID has no public IP"
log "Public IP: $PUBLIC_IP"

PRIVATE_IP=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text)

# ---------- runner -> Docker host SSH (CI deploys) ----------
# docker-host-sg allows port 22 from gitlab-runner-sg. Security-group rules only match
# private-IP traffic, so pipelines connect to the Docker host's private DNS name.
# Both create scripts run this, so it works whichever machine is created first.
link_runner_to_docker() {
  local vpc docker_sg runner_sg out
  vpc=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" --query 'Reservations[0].Instances[0].VpcId' --output text)
  docker_sg=$(aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$vpc" Name=group-name,Values=docker-host-sg \
    --query 'SecurityGroups[0].GroupId' --output text)
  runner_sg=$(aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$vpc" Name=group-name,Values=gitlab-runner-sg \
    --query 'SecurityGroups[0].GroupId' --output text)
  [[ $docker_sg != None && $runner_sg != None ]] || return 0
  if ! out=$(aws ec2 authorize-security-group-ingress --group-id "$docker_sg" \
               --protocol tcp --port 22 --source-group "$runner_sg" 2>&1); then
    grep -q 'InvalidPermission.Duplicate' <<<"$out" || { warn "Could not allow runner SSH: $out"; return 0; }
  fi
  log "Runner (gitlab-runner-sg) may SSH to the Docker host (docker-host-sg)"
}
link_runner_to_docker

# ---------- Route53 ----------
upsert_a() {  # upsert_a FQDN IP COMMENT
  log "Upserting A record $1 -> $2"
  local batch change_id
  batch=$(cat <<EOF
{
  "Comment": "$3",
  "Changes": [{
    "Action": "UPSERT",
    "ResourceRecordSet": {
      "Name": "$1",
      "Type": "A",
      "TTL": $TTL,
      "ResourceRecords": [{ "Value": "$2" }]
    }
  }]
}
EOF
)
  change_id=$(aws route53 change-resource-record-sets --hosted-zone-id "$ZONE_ID" \
    --change-batch "$batch" --query 'ChangeInfo.Id' --output text)
  aws route53 wait resource-record-sets-changed --id "$change_id"
  log "DNS change $change_id is INSYNC"
}
upsert_a "$RECORD_NAME" "$PUBLIC_IP" "$NAME ($INSTANCE_ID) public IP"
if [[ -n $PRIVATE_RECORD ]]; then
  [[ $PRIVATE_RECORD == *".$ZONE_NAME" ]] || die "$PRIVATE_RECORD is not inside hosted zone $ZONE_NAME"
  upsert_a "${PRIVATE_RECORD%.}" "$PRIVATE_IP" "$NAME ($INSTANCE_ID) private IP, for CI deploys"
fi

SSH_OPT=""
[[ -f ~/.ssh/$KEY_NAME.pem ]] && SSH_OPT="-i ~/.ssh/$KEY_NAME.pem "

cat <<EOF

Done.
  Account     : $ACCOUNT_ID ($REGION)
  Instance    : $INSTANCE_ID ($INSTANCE_TYPE, $MARKET_TYPE)
  Public IP   : $PUBLIC_IP
  Private IP  : $PRIVATE_IP${PRIVATE_RECORD:+  ($PRIVATE_RECORD)}
  DNS         : $RECORD_NAME
  SSH         : ssh ${SSH_OPT}$SSH_USER@$RECORD_NAME

Next (skip if you used --user-data):
  scp ${SSH_OPT}install-docker.sh $SSH_USER@$RECORD_NAME:
  ssh ${SSH_OPT}$SSH_USER@$RECORD_NAME 'sudo bash install-docker.sh'

SSH may take ~30s to come up after first boot.
EOF
