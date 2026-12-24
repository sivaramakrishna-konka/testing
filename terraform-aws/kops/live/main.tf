#------------------------------------------------------------------------------#
###                                 VPC                                      ###
#------------------------------------------------------------------------------#
module "vpc" {
  source = "../../modules/vpc"

  region      = var.region
  common_tags = var.common_tags

  vpc_cidr_block         = var.vpc_cidr_block
  availability_zones     = var.availability_zones
  web_subnet_cidr_blocks = var.web_subnet_cidr_blocks
  app_subnet_cidr_blocks = var.app_subnet_cidr_blocks
  db_subnet_cidr_blocks  = var.db_subnet_cidr_blocks

  nat_gateway_mode           = var.nat_gateway_mode
  db_subnets_internet_access = var.db_subnets_internet_access

  enable_flow_logs            = var.enable_flow_logs
  flow_logs_destination_type  = var.flow_logs_destination_type
  flow_logs_s3_bucket_arn     = var.flow_logs_s3_bucket_arn
  flow_logs_retention_in_days = var.flow_logs_retention_in_days

  enable_vpc_endpoints      = var.enable_vpc_endpoints
  vpc_endpoints             = var.vpc_endpoints
  interface_endpoint_sg_ids = var.interface_endpoint_sg_ids

  eks_cluster_name         = var.eks_cluster_name
  enable_eks_cluster_tags  = var.enable_eks_cluster_tags
  enable_internal_elb_tags = var.enable_internal_elb_tags
  enable_external_elb_tags = var.enable_external_elb_tags
  enable_karpenter         = var.enable_karpenter
}
