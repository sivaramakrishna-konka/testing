output "vpc_id" {
  description = "ID of the VPC"
  value       = aws_vpc.main.id
}

output "vpc_cidr_block" {
  description = "CIDR block of the VPC"
  value       = aws_vpc.main.cidr_block
}

output "igw_id" {
  description = "ID of the Internet Gateway"
  value       = aws_internet_gateway.main.id
}

output "web_subnet_ids" {
  description = "Web (public) subnet IDs"
  value       = aws_subnet.web[*].id
}

output "app_subnet_ids" {
  description = "App (private) subnet IDs"
  value       = aws_subnet.app[*].id
}

output "db_subnet_ids" {
  description = "DB subnet IDs"
  value       = aws_subnet.db[*].id
}

output "db_subnet_group_name" {
  description = "Name of the DB subnet group (null if not created)"
  value       = try(aws_db_subnet_group.main[0].name, null)
}

output "web_route_table_id" {
  description = "Web route table ID"
  value       = aws_route_table.web.id
}

output "app_route_table_ids" {
  description = "App route table IDs"
  value       = aws_route_table.app[*].id
}

output "db_route_table_ids" {
  description = "DB route table IDs"
  value       = aws_route_table.db[*].id
}

output "nat_gateway_ids" {
  description = "NAT gateway IDs (empty if nat_gateway_mode = none)"
  value       = aws_nat_gateway.main[*].id
}

output "nat_public_ips" {
  description = "Public IPs of the NAT gateways"
  value       = aws_eip.nat[*].public_ip
}

output "flow_log_id" {
  description = "VPC flow log ID (null if disabled)"
  value       = try(aws_flow_log.main[0].id, null)
}

output "flow_log_group_name" {
  description = "CloudWatch log group for flow logs (null if not using CloudWatch)"
  value       = try(aws_cloudwatch_log_group.flow_logs[0].name, null)
}

output "vpc_endpoint_ids" {
  description = "Map of endpoint key => endpoint ID"
  value       = { for k, v in aws_vpc_endpoint.this : k => v.id }
}
