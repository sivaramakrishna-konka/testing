# VPC module

Creates a 3-tier VPC: web (public), app (private) and DB subnets (one of each per AZ), an IGW, NAT gateways you can switch on or off, optional VPC flow logs, optional VPC endpoints, and optional EKS/Karpenter subnet tags.

## NAT gateway modes (`nat_gateway_mode`)

| Mode     | NAT GWs     | App route tables     | Use for                          |
|----------|-------------|----------------------|----------------------------------|
| `none`   | 0           | 1 (no internet)      | Labs, fully private workloads    |
| `single` | 1 (AZ #1)   | 1 → shared NAT       | Dev/test: cheaper                |
| `per_az` | 1 per AZ    | 1 per AZ → own NAT   | Prod: keeps working if an AZ fails |

DB subnets have **no internet route** by default. Set `db_subnets_internet_access = true` to route them through the NAT too.

## Flow logs

- `enable_flow_logs = true` with `flow_logs_destination_type = "cloud-watch-logs"` (default): creates the log group and an IAM role scoped to that group.
- `flow_logs_destination_type = "s3"`: pass an existing bucket in `flow_logs_s3_bucket_arn`. No IAM role is needed.

## Usage

```hcl
module "vpc" {
  source = "../../modules/vpc"

  region = "ap-south-1"
  common_tags = {
    Environment = "dev"
    Project     = "taskmgr"
    ManagedBy   = "terraform"
  }

  vpc_cidr_block             = "10.0.0.0/16"
  availability_zones         = ["ap-south-1a", "ap-south-1b"]
  web_subnet_cidr_blocks  = ["10.0.1.0/24", "10.0.2.0/24"]
  app_subnet_cidr_blocks = ["10.0.11.0/24", "10.0.12.0/24"]
  db_subnet_cidr_blocks      = ["10.0.21.0/24", "10.0.22.0/24"]

  nat_gateway_mode = "single" # none | single | per_az

  enable_flow_logs            = true
  flow_logs_retention_in_days = 7

  enable_vpc_endpoints = true
  vpc_endpoints = {
    s3 = { service = "s3", type = "Gateway", enabled = true }
  }
}
```

## Changes from the reference module

- `availability_zone` is now `availability_zones`.
- `enable_nat_gateway` (bool) was replaced by `nat_gateway_mode`.
- `enable_vpc_flow_logs_cw` was replaced by `enable_flow_logs` plus `flow_logs_destination_type`.
- `interface_endpoint_sg_id` (string) is now `interface_endpoint_sg_ids` (list).
- The flow-logs IAM policy is scoped to its log group instead of `*`.
- Log retention can now be set (the reference hard-coded 1 day).
- Karpenter discovery tags now go only on app subnets, where nodes run.
- DB subnets are isolated by default.
