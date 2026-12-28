output "vpc_id" {
  value = aws_vpc.this.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id

  depends_on = [aws_route.public_internet, aws_route_table_association.public]
}

output "task_subnet_ids" {
  description = "Private subnets when NAT is on, public subnets otherwise."
  value       = var.nat_enabled ? aws_subnet.private[*].id : aws_subnet.public[*].id

  # Tasks pull their image on start, so their way out must exist first.
  depends_on = [
    aws_route.public_internet,
    aws_route.private_nat,
    aws_route_table_association.public,
    aws_route_table_association.private,
  ]
}

output "data_subnet_ids" {
  value = aws_subnet.data[*].id
}
