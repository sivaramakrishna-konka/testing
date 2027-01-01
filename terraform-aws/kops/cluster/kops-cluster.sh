#!/usr/bin/env bash
# Manual kops cluster (see README "Manual steps"). Only stores the spec in S3;
# build it afterwards with: kops update cluster --yes --admin
set -euo pipefail   # stop on errors and on unset variables

export AWS_PROFILE=polukonda
export AWS_REGION=ap-south-1
export KOPS_STATE_STORE="s3://kops-state-650694420361-ap-south-1"   # kops bucket, NOT the tfstate one
export KOPS_CLUSTER_NAME="kops-cluster.konka.tech"   # subdomain of the Route53 zone -> api.kops-cluster.konka.tech

# Network from Terraform (dev state)
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # works from any folder
TF="terraform -chdir=$DIR/../live"
$TF init -reconfigure -input=false -backend-config="$DIR/../env/dev/backend.hcl" >/dev/null

VPC_ID=$($TF output -raw vpc_id)
WEB_SUBNETS=$($TF output -json web_subnet_ids | tr -d '[]" \n')   # id1,id2
echo "VPC=$VPC_ID  SUBNETS=$WEB_SUBNETS"

kops create cluster \
  --name "$KOPS_CLUSTER_NAME" \
  --cloud aws \
  --kubernetes-version 1.37.3 \
  --network-id "$VPC_ID" \
  --subnets "$WEB_SUBNETS" \
  --zones ap-south-1a,ap-south-1b \
  --topology public \
  --dns public \
  --dns-zone konka.tech \
  --networking cilium \
  --control-plane-zones ap-south-1a \
  --control-plane-size t3.medium \
  --control-plane-volume-size 40 \
  --node-count 2 \
  --node-size t3.medium \
  --node-volume-size 30 \
  --node-volume-type gp3 \
  --image 099720109477/ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-20261120 \
  --api-loadbalancer-type public \
  --admin-access 0.0.0.0/0   # API open to all IPs (dev only); still needs the admin cert to log in
