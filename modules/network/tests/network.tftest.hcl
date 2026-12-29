mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  name               = "demo"
  log_retention_days = 7
}

run "without_nat" {
  command = plan

  variables {
    nat_enabled       = false
    flow_logs_enabled = false
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 0 && length(aws_eip.nat) == 0 && length(aws_flow_log.this) == 0
    error_message = "Nothing billable should be created."
  }
}

run "with_nat" {
  command = plan

  variables {
    nat_enabled       = true
    flow_logs_enabled = true
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 2 && length(aws_route.private_nat) == 2
    error_message = "Each AZ needs its own NAT gateway and route."
  }

  assert {
    condition = length(distinct(concat(
      aws_subnet.public[*].cidr_block, aws_subnet.private[*].cidr_block, aws_subnet.data[*].cidr_block
    ))) == 6
    error_message = "Subnet ranges must not repeat."
  }
}

run "encryption_is_enforced_and_recorded" {
  command = plan

  variables {
    nat_enabled       = true
    flow_logs_enabled = true
    vpc_encryption    = "enforce"
  }

  assert {
    condition     = aws_vpc_encryption_control.this[0].mode == "enforce" && strcontains(aws_flow_log.this[0].log_format, "encryption-status")
    error_message = "Traffic inside the VPC must be encrypted, and the flow logs must show it."
  }
}
