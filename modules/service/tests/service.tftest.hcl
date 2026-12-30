mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  name                     = "demo"
  vpc_id                   = "vpc-1"
  public_subnet_ids        = ["subnet-1", "subnet-2"]
  task_subnet_ids          = ["subnet-3", "subnet-4"]
  assign_public_ip         = false
  task_security_group_id   = "sg-1"
  image                    = "example.com/demo:v1"
  port                     = 8080
  health_path              = "/healthz"
  cpu                      = 256
  memory                   = 512
  cpu_architecture         = "X86_64"
  readonly_root_filesystem = true
  environment              = {}
  secrets                  = {}
  secret_arns              = []
  min_tasks                = 2
  max_tasks                = 10
  target_cpu_percent       = 60
  on_demand_base           = 2
  on_demand_weight         = 1
  container_insights       = true
  deletion_protection      = true
  domain                   = null
  log_retention_days       = 30
  waf_enabled              = true
  waf_rate_limit           = 2000
}

run "waf_blocks_by_default_except_large_bodies" {
  command = plan

  assert {
    condition     = length(aws_wafv2_web_acl_association.this) == 1
    error_message = "The WAF must be attached to the load balancer."
  }

  assert {
    condition     = length([for r in aws_wafv2_web_acl.this[0].rule : r if length(r.override_action) > 0 && length(r.override_action[0].count) > 0]) == 0
    error_message = "Managed rule groups must block, not only count."
  }
}

run "waf_counts_only_the_rules_you_name" {
  command = plan

  variables {
    waf_count_rules = ["CrossSiteScripting_BODY", "GenericLFI_BODY"]
  }

  assert {
    condition = toset(flatten([
      for r in aws_wafv2_web_acl.this[0].rule : [
        for s in r.statement[0].managed_rule_group_statement : [for o in s.rule_action_override : "${s.name}/${o.name}"]
      ]
      ])) == toset([
      "AWSManagedRulesCommonRuleSet/CrossSiteScripting_BODY",
      "AWSManagedRulesCommonRuleSet/GenericLFI_BODY",
      "AWSManagedRulesCommonRuleSet/SizeRestrictions_BODY",
    ])
    error_message = "Only the named rules and the body size rule may stop blocking."
  }
}

run "waf_rejects_unknown_rules" {
  command = plan

  variables {
    waf_count_rules = ["GenericLFI_BODDY"]
  }

  expect_failures = [var.waf_count_rules]
}

run "waf_can_be_off" {
  command = plan

  variables {
    waf_enabled = false
  }

  assert {
    condition     = length(aws_wafv2_web_acl.this) == 0 && length(aws_cloudwatch_log_group.waf) == 0
    error_message = "Nothing billable should be created when the WAF is off."
  }
}

run "rolls_back_bad_releases" {
  command = plan

  assert {
    condition     = aws_ecs_service.this.deployment_circuit_breaker[0].enable && aws_ecs_service.this.deployment_circuit_breaker[0].rollback
    error_message = "A failed release must roll back by itself."
  }
}

run "tasks_accept_traffic_only_from_the_load_balancer" {
  command = plan

  assert {
    condition     = aws_vpc_security_group_ingress_rule.tasks_from_alb.cidr_ipv4 == null && aws_vpc_security_group_ingress_rule.tasks_from_alb.from_port == 8080
    error_message = "Tasks must not be open to an address range."
  }
}

run "domain_redirects_to_https" {
  command = plan

  variables {
    domain = { name = "app.example.com", zone_id = "Z123" }
  }

  assert {
    condition     = one(aws_lb_listener.http.default_action).type == "redirect" && length(aws_lb_listener.https) == 1
    error_message = "HTTP must only redirect when a domain is set."
  }
}

run "all_spot_when_no_on_demand" {
  command = plan

  variables {
    on_demand_base   = 0
    on_demand_weight = 0
  }

  assert {
    condition     = one(aws_ecs_service.this.capacity_provider_strategy).capacity_provider == "FARGATE_SPOT"
    error_message = "dev should run on Spot only."
  }
}

run "survives_a_sharp_jump_in_traffic" {
  command = plan

  assert {
    condition     = aws_cloudwatch_metric_alarm.surge.evaluation_periods * aws_cloudwatch_metric_alarm.surge.period <= 60
    error_message = "Capacity must grow after one busy minute."
  }

  assert {
    condition     = aws_lb_target_group.this.health_check[0].interval * aws_lb_target_group.this.health_check[0].unhealthy_threshold >= 60
    error_message = "A task that is only busy must not be replaced before autoscaling can help."
  }
}

run "regulated_uses_no_spot_and_logs_requests" {
  command = plan

  variables {
    spot_enabled        = false
    access_logs_enabled = true
    deletion_protection = true
  }

  assert {
    condition     = alltrue([for s in aws_ecs_service.this.capacity_provider_strategy : s.capacity_provider == "FARGATE"])
    error_message = "No task may run on Spot."
  }

  assert {
    condition     = aws_lb.this.access_logs[0].enabled && !aws_s3_bucket.access_logs[0].force_destroy && aws_s3_bucket_public_access_block.access_logs[0].restrict_public_buckets
    error_message = "Access logs must be on, private and protected."
  }
}
