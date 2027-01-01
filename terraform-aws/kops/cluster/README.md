# kops cluster

```
kops/cluster/
├── cluster.tmpl.yaml    # Cluster + InstanceGroups (Go template)
├── values/dev.yaml      # THE file to edit: name, DNS, API mode, sizes, disks, etcd volumes
├── kops.sh              # reads subnets from terraform output -> renders -> runs kops
└── .build/<env>/        # generated, git-ignored: network.yaml + cluster.yaml
```

Terraform (`tfr kops dev apply`) owns the VPC and subnets. `kops.sh` runs `terraform output` (`vpc_id`, `web_subnet_ids`, `app_subnet_ids`), gets each subnet's AZ and CIDR from AWS, adds your current public IP for API access, and renders the spec.

## What to edit before creating (`values/dev.yaml`)

| Setting | What it controls | Change later? |
|---|---|---|
| `clusterName` | cluster name; with `dns.type: public` it must end in `.<dns.zone>` | no (recreate) |
| `dns.type` / `dns.zone` | `public` = Route53 records in the zone, `none` = no DNS (`.k8s.local` names) | no (recreate) |
| `api.mode` | `dns` = no API load balancer, `loadBalancer` = NLB in front of the API | yes (`kr dev apply`) |
| `apiAccessExtra` | extra CIDRs allowed to reach the API (your IP is always added) | yes |
| `controlPlane.*` / `nodes.*` | machine type, count, root disk size (`rootVolumeSize`, GB) | yes (rolling update) |
| `etcd.mainVolumeSize` / `eventsVolumeSize` | etcd data disks in GB (default 20 each) | **no**: only used at create |

`kops.sh` refuses combinations that can't work, such as `dns.type: none` with a `konka.tech` name. Then: `kr dev render` → check `.build/dev/cluster.yaml` → `kr dev create`.

## Topology (`values/<env>.yaml` → `topology`)

| Value | Control plane + nodes | API LB / public LBs | Needs NAT |
|---|---|---|---|
| `public` (now) | **web** subnets, public IPs | web | no |
| `private` (later) | **app** subnets | web (Utility) | yes: set `nat_gateway_mode = "single"` first |

To switch later, set `topology: private`, apply the NAT change with Terraform, then run `kr dev apply` (it replaces the nodes with a rolling update).

## One-time: kops state bucket (run before the first create)

```bash
B=kops-state-650694420361-ap-south-1
aws s3api create-bucket --bucket $B --region ap-south-1 \
  --create-bucket-configuration LocationConstraint=ap-south-1 --profile polukonda
aws s3api put-bucket-versioning --bucket $B --versioning-configuration Status=Enabled --profile polukonda
aws s3api put-bucket-encryption --bucket $B --profile polukonda \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-public-access-block --bucket $B --profile polukonda \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

## Usage

```bash
# alias kr = ./kops.sh (works from any folder, Tab-completes env -> action)
kr                  # MENU: status/render/create/apply/validate/kubeconfig/recreate/delete, q quits
                    # (returns to the menu after each action; an error or "Cancelled" also returns)

# or one action and exit:
kr dev status       # cluster, instance groups, nodes, EBS volumes (read-only)
kr dev render       # check .build/dev/cluster.yaml, no changes made
kr dev create       # preview -> yes -> builds -> waits until healthy (~5-10 min)
kr dev recreate     # delete (type name) -> create -> validate, in one go
kr dev validate     # waits until healthy
kr dev apply        # after editing values/template: diff -> replace -> update -> rolling-update
kr dev delete       # ALWAYS before `tfr kops dev destroy`
```

Your IP changes → run `kr dev apply` to update `kubernetesApiAccess`.

## Manual steps (without `kops.sh`)

The same cluster built by hand with `kops create cluster` flags, so you can see what each step does. Use **either** this **or** `kr` for a cluster, not both: `kr dev apply` replaces the stored spec with the one rendered from the template, which would undo any manual edits.

### 1. Session variables

```bash
export AWS_PROFILE=polukonda
export AWS_REGION=ap-south-1
export KOPS_STATE_STORE=s3://kops-state-650694420361-ap-south-1   # bucket from the one-time step above
export NAME=dev.k8s.local                                         # .k8s.local = gossip, no Route53
```

### 2. Read the network from Terraform

```bash
cd ~/ai-devops/terraform-aws/kops/cluster
terraform -chdir=../live init -reconfigure -backend-config=../env/dev/backend.hcl

VPC_ID=$(terraform -chdir=../live output -raw vpc_id)
WEB_SUBNETS=$(terraform -chdir=../live output -json web_subnet_ids | tr -d '[]" \n')   # id1,id2
MY_IP=$(curl -fsS https://checkip.amazonaws.com)/32

# Check: each subnet's AZ (the zones passed to --zones must match)
aws ec2 describe-subnets --subnet-ids ${WEB_SUBNETS//,/ } \
  --query 'Subnets[].[SubnetId,AvailabilityZone,CidrBlock]' --output table
```

### 3. Create the cluster spec (stored in S3; nothing is built in AWS yet)

```bash
kops create cluster \
  --name $NAME \
  --cloud aws \
  --kubernetes-version 1.37.3 \
  --network-id $VPC_ID \
  --subnets $WEB_SUBNETS \
  --zones ap-south-1a,ap-south-1b \
  --topology public \
  --dns none \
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
  --admin-access $MY_IP
```

| Flag | Why |
|---|---|
| `--network-id`, `--subnets` | use the Terraform VPC and web subnets (kops only tags them, never creates or deletes them) |
| `--topology public` | control plane and nodes get public IPs in the web subnets, so no NAT is needed |
| `--dns none` | gossip-based cluster (`.k8s.local`), no hosted zone |
| `--admin-access` | only your IP can reach the API (and SSH, since `--ssh-access` defaults to it) |

Tip: add `--dry-run -o yaml > manual.yaml` to only print the spec, then compare it with `.build/dev/cluster.yaml`.

Check what was stored:

```bash
kops get cluster
kops get ig --name $NAME          # control-plane-ap-south-1a + nodes-ap-south-1a/b
```

### 4. (Optional) Edit what flags can't set

These settings are in `cluster.tmpl.yaml` but have no `create cluster` flag:

```bash
kops edit cluster --name $NAME
```

```yaml
spec:
  kubeProxy:
    enabled: false              # Cilium replaces kube-proxy
  networking:
    cilium:
      enableNodePort: true
  sshAccess: []                 # no SSH; use SSM Session Manager
  externalPolicies:             # SSM access for the instances
    control-plane:
    - arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
    node:
    - arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
```

Instance groups (root volume encryption, IMDSv2 hop limit):

```bash
kops edit ig control-plane-ap-south-1a --name $NAME
kops edit ig nodes-ap-south-1a --name $NAME
```

### 5. Build it in AWS

```bash
kops update cluster --name $NAME               # preview: lists every AWS resource it will create
kops update cluster --name $NAME --yes --admin # create them + write admin kubeconfig (valid 18h)
```

### 6. Wait until it's healthy (~5-10 min)

```bash
kops validate cluster --name $NAME --wait 15m
kubectl get nodes -o wide
kubectl -n kube-system get pods
```

Kubeconfig expired: `kops export kubeconfig --name $NAME --admin`

### 7. Change something later

```bash
kops edit cluster --name $NAME                 # or: kops edit ig nodes-ap-south-1a --name $NAME
kops update cluster --name $NAME               # preview
kops update cluster --name $NAME --yes         # apply to AWS (launch templates, SGs, ...)
kops rolling-update cluster --name $NAME       # preview: which nodes need replacing
kops rolling-update cluster --name $NAME --yes # replace them one by one
```

Your IP changed: `kops edit cluster` → `kubernetesApiAccess`, then `update --yes` (no rolling update needed).

### 8. Delete

```bash
kops delete cluster --name $NAME               # preview
kops delete cluster --name $NAME --yes         # deletes all kops resources; the VPC stays (Terraform owns it)
```

Always delete the cluster **before** `tfr kops dev destroy`; otherwise Terraform can't delete subnets that still have kops instances and load balancers in them.
