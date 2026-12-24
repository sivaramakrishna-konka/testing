#------------------------------------------------------------------------------#
###                               General                                    ###
#------------------------------------------------------------------------------#
variable "common_tags" {
  description = "Common tags applied to all resources. Must contain 'Environment' and 'Project' keys (used for naming)."
  type        = map(string)

  validation {
    condition     = contains(keys(var.common_tags), "Environment") && contains(keys(var.common_tags), "Project")
    error_message = "common_tags must contain both 'Environment' and 'Project' keys."
  }
}

variable "region" {
  description = "AWS region (used to build VPC endpoint service names)."
  type        = string
}

#------------------------------------------------------------------------------#
###                            VPC & Subnets                                 ###
#------------------------------------------------------------------------------#
variable "vpc_cidr_block" {
  description = "CIDR block for the VPC."
  type        = string

  validation {
    condition     = can(cidrhost(var.vpc_cidr_block, 0))
    error_message = "vpc_cidr_block must be a valid IPv4 CIDR, e.g. 10.0.0.0/16."
  }
}

variable "availability_zones" {
  description = "AZs to spread subnets across. Subnet lists below are matched to these by index."
  type        = list(string)

  validation {
    condition     = length(var.availability_zones) >= 2
    error_message = "Provide at least 2 availability zones for high availability."
  }
}

variable "web_subnet_cidr_blocks" {
  description = "CIDRs for web (public) subnets - one per AZ. Routed to the IGW."
  type        = list(string)
}

variable "app_subnet_cidr_blocks" {
  description = "CIDRs for app (private) subnets - one per AZ. Routed to the NAT gateway (if enabled)."
  type        = list(string)
}

variable "db_subnet_cidr_blocks" {
  description = "CIDRs for database subnets - one per AZ. Isolated by default (no internet route)."
  type        = list(string)
}

variable "create_db_subnet_group" {
  description = "Create an RDS DB subnet group from the DB subnets."
  type        = bool
  default     = true
}

variable "db_subnets_internet_access" {
  description = "If true, DB subnets also get a 0.0.0.0/0 route to the NAT gateway (needs NAT enabled). Keep false unless you really need it."
  type        = bool
  default     = false
}

#------------------------------------------------------------------------------#
###                              NAT Gateway                                 ###
#------------------------------------------------------------------------------#
variable "nat_gateway_mode" {
  description = <<-EOT
    NAT gateway setup:
      "none"   - no NAT gateway (app subnets have no internet egress)
      "single" - one NAT gateway in the first web subnet, shared by all AZs (cheaper)
      "per_az" - one NAT gateway per AZ, each AZ's app subnet uses its own (HA)
  EOT
  type        = string
  default     = "single"

  validation {
    condition     = contains(["none", "single", "per_az"], var.nat_gateway_mode)
    error_message = "nat_gateway_mode must be one of: none, single, per_az."
  }
}

#------------------------------------------------------------------------------#
###                              VPC Flow Logs                               ###
#------------------------------------------------------------------------------#
variable "enable_flow_logs" {
  description = "Enable VPC flow logs."
  type        = bool
  default     = false
}

variable "flow_logs_destination_type" {
  description = "Where to send flow logs: \"cloud-watch-logs\" or \"s3\"."
  type        = string
  default     = "cloud-watch-logs"

  validation {
    condition     = contains(["cloud-watch-logs", "s3"], var.flow_logs_destination_type)
    error_message = "flow_logs_destination_type must be either cloud-watch-logs or s3."
  }
}

variable "flow_logs_s3_bucket_arn" {
  description = "Existing S3 bucket ARN for flow logs (required when flow_logs_destination_type = \"s3\")."
  type        = string
  default     = ""
}

variable "flow_logs_traffic_type" {
  description = "Traffic to capture: ACCEPT, REJECT or ALL."
  type        = string
  default     = "ALL"

  validation {
    condition     = contains(["ACCEPT", "REJECT", "ALL"], var.flow_logs_traffic_type)
    error_message = "flow_logs_traffic_type must be ACCEPT, REJECT or ALL."
  }
}

variable "flow_logs_retention_in_days" {
  description = "CloudWatch log group retention for flow logs."
  type        = number
  default     = 7
}

variable "flow_logs_max_aggregation_interval" {
  description = "Max aggregation interval in seconds: 60 or 600."
  type        = number
  default     = 600

  validation {
    condition     = contains([60, 600], var.flow_logs_max_aggregation_interval)
    error_message = "flow_logs_max_aggregation_interval must be 60 or 600."
  }
}

#------------------------------------------------------------------------------#
###                              VPC Endpoints                               ###
#------------------------------------------------------------------------------#
variable "enable_vpc_endpoints" {
  description = "Master switch for all VPC endpoints."
  type        = bool
  default     = false
}

variable "vpc_endpoints" {
  description = <<-EOT
    VPC endpoint definitions. Example:
      {
        s3  = { service = "s3",      type = "Gateway",   enabled = true }
        ecr = { service = "ecr.api", type = "Interface", enabled = true }
      }
  EOT
  type = map(object({
    service = string
    type    = string # Gateway | Interface
    enabled = bool
  }))
  default = {}

  validation {
    condition = alltrue([
      for k, v in var.vpc_endpoints : contains(["Gateway", "Interface"], v.type)
    ])
    error_message = "VPC endpoint type must be either 'Gateway' or 'Interface'."
  }
}

variable "interface_endpoint_sg_ids" {
  description = "Security group IDs attached to Interface endpoints (must allow 443 from the VPC)."
  type        = list(string)
  default     = []
}

#------------------------------------------------------------------------------#
###                           EKS / Karpenter Tags                           ###
#------------------------------------------------------------------------------#
variable "eks_cluster_name" {
  description = "EKS cluster name used in kubernetes.io/cluster and karpenter tags. Defaults to <Environment>-<Project>-eks-cluster."
  type        = string
  default     = ""
}

variable "enable_eks_cluster_tags" {
  description = "Add kubernetes.io/cluster/<name> = owned tags to VPC and subnets."
  type        = bool
  default     = false
}

variable "enable_internal_elb_tags" {
  description = "Add kubernetes.io/role/internal-elb = 1 to app subnets."
  type        = bool
  default     = false
}

variable "enable_external_elb_tags" {
  description = "Add kubernetes.io/role/elb = 1 to web subnets."
  type        = bool
  default     = false
}

variable "enable_karpenter" {
  description = "Add karpenter.sh/discovery tags to app subnets."
  type        = bool
  default     = false
}
