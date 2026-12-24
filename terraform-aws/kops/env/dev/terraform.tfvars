region      = "ap-south-1"
aws_profile = "polukonda"

common_tags = {
  Environment = "dev"
  Project     = "kops"
  ManagedBy   = "terraform"
}

#----------------------------- VPC -----------------------------#
vpc_cidr_block         = "10.10.0.0/16"
availability_zones     = ["ap-south-1a", "ap-south-1b"]
web_subnet_cidr_blocks = ["10.10.1.0/24", "10.10.2.0/24"]
app_subnet_cidr_blocks = ["10.10.11.0/24", "10.10.12.0/24"]
db_subnet_cidr_blocks  = ["10.10.21.0/24", "10.10.22.0/24"]

# Dev: one shared NAT to save cost
nat_gateway_mode = "none"

#-------------------------- Flow Logs --------------------------#
enable_flow_logs            = false
flow_logs_retention_in_days = 3

#------------------------ VPC Endpoints ------------------------#
enable_vpc_endpoints = false
vpc_endpoints = {
  s3 = { service = "s3", type = "Gateway", enabled = true }
}

#-------------------------- K8s Tags ---------------------------#
enable_eks_cluster_tags  = false
enable_external_elb_tags = false
enable_internal_elb_tags = false
enable_karpenter         = false
