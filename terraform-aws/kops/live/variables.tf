#------------------------------------------------------------------------------#
###                               General                                    ###
#------------------------------------------------------------------------------#
variable "region" {
  description = "AWS region"
  type        = string
}

variable "aws_profile" {
  description = "AWS CLI profile for the provider. Leave null in CI to use env vars / instance role."
  type        = string
  default     = null
}

variable "common_tags" {
  description = "Tags applied to all resources. Must include Environment and Project."
  type        = map(string)
}

#------------------------------------------------------------------------------#
###                                 VPC                                      ###
#------------------------------------------------------------------------------#
variable "vpc_cidr_block" {
  type = string
}

variable "availability_zones" {
  type = list(string)
}

variable "web_subnet_cidr_blocks" {
  type = list(string)
}

variable "app_subnet_cidr_blocks" {
  type = list(string)
}

variable "db_subnet_cidr_blocks" {
  type = list(string)
}

variable "nat_gateway_mode" {
  description = "none | single | per_az"
  type        = string
  default     = "single"
}

variable "db_subnets_internet_access" {
  type    = bool
  default = false
}

variable "enable_flow_logs" {
  type    = bool
  default = false
}

variable "flow_logs_destination_type" {
  type    = string
  default = "cloud-watch-logs"
}

variable "flow_logs_s3_bucket_arn" {
  type    = string
  default = ""
}

variable "flow_logs_retention_in_days" {
  type    = number
  default = 7
}

variable "enable_vpc_endpoints" {
  type    = bool
  default = false
}

variable "vpc_endpoints" {
  type = map(object({
    service = string
    type    = string
    enabled = bool
  }))
  default = {}
}

variable "interface_endpoint_sg_ids" {
  type    = list(string)
  default = []
}

#------------------------------------------------------------------------------#
###                            EKS / K8s Tags                                ###
#------------------------------------------------------------------------------#
variable "eks_cluster_name" {
  type    = string
  default = ""
}

variable "enable_eks_cluster_tags" {
  type    = bool
  default = false
}

variable "enable_internal_elb_tags" {
  type    = bool
  default = false
}

variable "enable_external_elb_tags" {
  type    = bool
  default = false
}

variable "enable_karpenter" {
  type    = bool
  default = false
}
