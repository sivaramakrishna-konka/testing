#------------------------------------------------------------------------------#
###                                  Locals                                  ###
#------------------------------------------------------------------------------#
locals {
  prefix   = "${var.common_tags["Environment"]}-${var.common_tags["Project"]}"
  az_count = length(var.availability_zones)

  # Short AZ suffix for names: ap-south-1a -> "1a"
  az_suffix = [for az in var.availability_zones : element(split("-", az), length(split("-", az)) - 1)]

  # NAT: none -> 0, single -> 1, per_az -> one per AZ
  nat_gateway_count = {
    none   = 0
    single = 1
    per_az = local.az_count
  }[var.nat_gateway_mode]

  # per_az needs one app (and DB) route table per AZ; otherwise one shared table is enough
  app_rt_count = var.nat_gateway_mode == "per_az" ? local.az_count : 1

  eks_cluster_name = var.eks_cluster_name != "" ? var.eks_cluster_name : "${local.prefix}-eks-cluster"

  enabled_endpoints = var.enable_vpc_endpoints ? {
    for k, v in var.vpc_endpoints : k => v if v.enabled
  } : {}

  eks_cluster_tags = var.enable_eks_cluster_tags ? {
    "kubernetes.io/cluster/${local.eks_cluster_name}" = "owned"
  } : {}

  internal_elb_tags = var.enable_internal_elb_tags ? { "kubernetes.io/role/internal-elb" = "1" } : {}
  external_elb_tags = var.enable_external_elb_tags ? { "kubernetes.io/role/elb" = "1" } : {}
  karpenter_tags    = var.enable_karpenter ? { "karpenter.sh/discovery" = local.eks_cluster_name } : {}

  flow_logs_cw = var.enable_flow_logs && var.flow_logs_destination_type == "cloud-watch-logs"
  flow_logs_s3 = var.enable_flow_logs && var.flow_logs_destination_type == "s3"
}

#------------------------------------------------------------------------------#
###                                   VPC                                    ###
#------------------------------------------------------------------------------#
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr_block
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.common_tags, { Name = "${local.prefix}-vpc" }, local.eks_cluster_tags)
}

#------------------------------------------------------------------------------#
###                             Internet Gateway                             ###
#------------------------------------------------------------------------------#
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = merge(var.common_tags, { Name = "${local.prefix}-igw" })
}

#------------------------------------------------------------------------------#
###                      Web, App & DB Subnets                               ###
#------------------------------------------------------------------------------#
resource "aws_subnet" "web" {
  count                   = length(var.web_subnet_cidr_blocks)
  vpc_id                  = aws_vpc.main.id
  availability_zone       = var.availability_zones[count.index]
  cidr_block              = var.web_subnet_cidr_blocks[count.index]
  map_public_ip_on_launch = true

  tags = merge(
    var.common_tags,
    { Name = "${local.prefix}-web-subnet-${local.az_suffix[count.index]}", Tier = "web" },
    local.eks_cluster_tags,
    local.external_elb_tags,
  )
}

resource "aws_subnet" "app" {
  count             = length(var.app_subnet_cidr_blocks)
  vpc_id            = aws_vpc.main.id
  availability_zone = var.availability_zones[count.index]
  cidr_block        = var.app_subnet_cidr_blocks[count.index]

  tags = merge(
    var.common_tags,
    { Name = "${local.prefix}-app-subnet-${local.az_suffix[count.index]}", Tier = "app" },
    local.eks_cluster_tags,
    local.internal_elb_tags,
    local.karpenter_tags,
  )
}

resource "aws_subnet" "db" {
  count             = length(var.db_subnet_cidr_blocks)
  vpc_id            = aws_vpc.main.id
  availability_zone = var.availability_zones[count.index]
  cidr_block        = var.db_subnet_cidr_blocks[count.index]

  tags = merge(
    var.common_tags,
    { Name = "${local.prefix}-db-subnet-${local.az_suffix[count.index]}", Tier = "db" },
  )
}

resource "aws_db_subnet_group" "main" {
  count      = var.create_db_subnet_group && length(aws_subnet.db) > 0 ? 1 : 0
  name       = "${local.prefix}-db-subnet-group"
  subnet_ids = aws_subnet.db[*].id

  tags = merge(var.common_tags, { Name = "${local.prefix}-db-subnet-group" })
}

#------------------------------------------------------------------------------#
###                          Elastic IPs & NAT Gateways                      ###
#------------------------------------------------------------------------------#
resource "aws_eip" "nat" {
  count  = local.nat_gateway_count
  domain = "vpc"

  tags = merge(var.common_tags, { Name = "${local.prefix}-nat-eip-${local.az_suffix[count.index]}" })

  depends_on = [aws_internet_gateway.main]
}

resource "aws_nat_gateway" "main" {
  count         = local.nat_gateway_count
  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.web[count.index].id # single -> web[0]; per_az -> one per AZ

  tags = merge(var.common_tags, { Name = "${local.prefix}-nat-gw-${local.az_suffix[count.index]}" })

  depends_on = [aws_internet_gateway.main]
}

#------------------------------------------------------------------------------#
###                              Route Tables                                ###
#------------------------------------------------------------------------------#
# Web: one table, default route -> IGW
resource "aws_route_table" "web" {
  vpc_id = aws_vpc.main.id
  tags   = merge(var.common_tags, { Name = "${local.prefix}-web-rt" })
}

resource "aws_route" "web_internet" {
  route_table_id         = aws_route_table.web.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
}

resource "aws_route_table_association" "web" {
  count          = length(aws_subnet.web)
  subnet_id      = aws_subnet.web[count.index].id
  route_table_id = aws_route_table.web.id
}

# App: one table (none/single) or one per AZ (per_az), default route -> NAT
resource "aws_route_table" "app" {
  count  = local.app_rt_count
  vpc_id = aws_vpc.main.id
  tags = merge(var.common_tags, {
    Name = local.app_rt_count > 1 ? "${local.prefix}-app-rt-${local.az_suffix[count.index]}" : "${local.prefix}-app-rt"
  })
}

resource "aws_route" "app_nat" {
  count                  = local.nat_gateway_count > 0 ? local.app_rt_count : 0
  route_table_id         = aws_route_table.app[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main[min(count.index, local.nat_gateway_count - 1)].id
}

resource "aws_route_table_association" "app" {
  count          = length(aws_subnet.app)
  subnet_id      = aws_subnet.app[count.index].id
  route_table_id = aws_route_table.app[min(count.index, local.app_rt_count - 1)].id
}

# DB: isolated by default; optional NAT route via db_subnets_internet_access
resource "aws_route_table" "db" {
  count  = local.app_rt_count
  vpc_id = aws_vpc.main.id
  tags = merge(var.common_tags, {
    Name = local.app_rt_count > 1 ? "${local.prefix}-db-rt-${local.az_suffix[count.index]}" : "${local.prefix}-db-rt"
  })
}

resource "aws_route" "db_nat" {
  count                  = var.db_subnets_internet_access && local.nat_gateway_count > 0 ? local.app_rt_count : 0
  route_table_id         = aws_route_table.db[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main[min(count.index, local.nat_gateway_count - 1)].id
}

resource "aws_route_table_association" "db" {
  count          = length(aws_subnet.db)
  subnet_id      = aws_subnet.db[count.index].id
  route_table_id = aws_route_table.db[min(count.index, local.app_rt_count - 1)].id
}

#------------------------------------------------------------------------------#
###                             VPC Flow Logs                                ###
#------------------------------------------------------------------------------#
resource "aws_cloudwatch_log_group" "flow_logs" {
  count             = local.flow_logs_cw ? 1 : 0
  name              = "/aws/vpc-flow-logs/${local.prefix}"
  retention_in_days = var.flow_logs_retention_in_days

  tags = merge(var.common_tags, { Name = "${local.prefix}-vpc-flow-logs" })
}

data "aws_iam_policy_document" "flow_logs_assume" {
  count = local.flow_logs_cw ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "flow_logs" {
  count              = local.flow_logs_cw ? 1 : 0
  name               = "${local.prefix}-vpc-flow-logs-role"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_assume[0].json

  tags = var.common_tags
}

data "aws_iam_policy_document" "flow_logs" {
  count = local.flow_logs_cw ? 1 : 0

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
    ]
    # Scoped to this log group only (not "*")
    resources = [
      aws_cloudwatch_log_group.flow_logs[0].arn,
      "${aws_cloudwatch_log_group.flow_logs[0].arn}:*",
    ]
  }
}

resource "aws_iam_role_policy" "flow_logs" {
  count  = local.flow_logs_cw ? 1 : 0
  name   = "${local.prefix}-vpc-flow-logs-policy"
  role   = aws_iam_role.flow_logs[0].id
  policy = data.aws_iam_policy_document.flow_logs[0].json
}

resource "aws_flow_log" "main" {
  count = var.enable_flow_logs ? 1 : 0

  vpc_id                   = aws_vpc.main.id
  traffic_type             = var.flow_logs_traffic_type
  max_aggregation_interval = var.flow_logs_max_aggregation_interval
  log_destination_type     = var.flow_logs_destination_type
  log_destination          = local.flow_logs_cw ? aws_cloudwatch_log_group.flow_logs[0].arn : var.flow_logs_s3_bucket_arn
  iam_role_arn             = local.flow_logs_cw ? aws_iam_role.flow_logs[0].arn : null

  tags = merge(var.common_tags, { Name = "${local.prefix}-vpc-flow-logs" })

  lifecycle {
    precondition {
      condition     = !local.flow_logs_s3 || var.flow_logs_s3_bucket_arn != ""
      error_message = "flow_logs_s3_bucket_arn is required when flow_logs_destination_type = \"s3\"."
    }
  }
}

#------------------------------------------------------------------------------#
###                             VPC Endpoints                                ###
#------------------------------------------------------------------------------#
resource "aws_vpc_endpoint" "this" {
  for_each = local.enabled_endpoints

  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.region}.${each.value.service}"
  vpc_endpoint_type = each.value.type

  # Gateway (s3, dynamodb) -> attached to app + DB route tables
  route_table_ids = each.value.type == "Gateway" ? concat(aws_route_table.app[*].id, aws_route_table.db[*].id) : null

  # Interface -> ENIs in app subnets
  subnet_ids          = each.value.type == "Interface" ? aws_subnet.app[*].id : null
  security_group_ids  = each.value.type == "Interface" ? var.interface_endpoint_sg_ids : null
  private_dns_enabled = each.value.type == "Interface" ? true : null

  tags = merge(var.common_tags, { Name = "${local.prefix}-${replace(each.key, "_", "-")}-endpoint" })
}

#------------------------------------------------------------------------------#
###                               Checks                                     ###
#------------------------------------------------------------------------------#
check "subnet_counts_match_azs" {
  assert {
    condition = alltrue([
      length(var.web_subnet_cidr_blocks) == local.az_count,
      length(var.app_subnet_cidr_blocks) == local.az_count,
      length(var.db_subnet_cidr_blocks) == local.az_count,
    ])
    error_message = "Each subnet CIDR list should have exactly one entry per availability zone."
  }
}

check "db_internet_needs_nat" {
  assert {
    condition     = !var.db_subnets_internet_access || var.nat_gateway_mode != "none"
    error_message = "db_subnets_internet_access = true has no effect when nat_gateway_mode = \"none\"."
  }
}
