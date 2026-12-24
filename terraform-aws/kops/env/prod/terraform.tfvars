region      = "ap-south-1"
aws_profile = "polukonda"

common_tags = {
  Environment = "prod"
  Project     = "kops"
  ManagedBy   = "terraform"
}

#----------------------------- VPC -----------------------------#
vpc_cidr_block         = "10.20.0.0/16"
availability_zones     = ["ap-south-1a", "ap-south-1b"]
web_subnet_cidr_blocks = ["10.20.1.0/24", "10.20.2.0/24"]
app_subnet_cidr_blocks = ["10.20.11.0/24", "10.20.12.0/24"]
db_subnet_cidr_blocks  = ["10.20.21.0/24", "10.20.22.0/24"]

# Prod: one NAT per AZ so an AZ outage doesn't cut egress for the other
nat_gateway_mode = "per_az"

#-------------------------- Flow Logs --------------------------#
enable_flow_logs            = true
flow_logs_retention_in_days = 30

#------------------------ VPC Endpoints ------------------------#
enable_vpc_endpoints = true
vpc_endpoints = {
  s3 = { service = "s3", type = "Gateway", enabled = true }
}

#-------------------------- K8s Tags ---------------------------#
enable_eks_cluster_tags  = false
enable_external_elb_tags = false
enable_internal_elb_tags = false
enable_karpenter         = false
