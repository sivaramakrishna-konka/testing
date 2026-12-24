# kops cluster

```
kops/cluster/
├── cluster.tmpl.yaml    # Cluster + InstanceGroups (Go template)
├── values/dev.yaml      # static values per env (name, sizes, version, topology)
├── kops.sh              # reads subnets from terraform output -> renders -> runs kops
└── .build/<env>/        # generated, git-ignored: network.yaml + cluster.yaml
```

Terraform (`tfr kops dev apply`) owns the VPC and subnets. `kops.sh` runs `terraform output` (`vpc_id`, `web_subnet_ids`, `app_subnet_ids`), gets each subnet's AZ and CIDR from AWS, adds your current public IP for API access, and renders the spec.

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
kr dev render       # check .build/dev/cluster.yaml, no changes made
kr dev create       # preview -> yes -> builds (~5-10 min)
kr dev validate     # waits until healthy
kr dev apply        # after editing values/template: diff -> replace -> update -> rolling-update
kr dev delete       # ALWAYS before `tfr kops dev destroy`
```

Your IP changes → run `kr dev apply` to update `kubernetesApiAccess`.
