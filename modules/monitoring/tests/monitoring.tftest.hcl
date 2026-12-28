mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
}

variables {
  name                = "demo"
  alert_email         = null
  slo                 = { availability = 99.9, latency = 99, latency_ms = 1000 }
  runbook_url         = "https://example.com/runbooks"
  load_balancer       = "app/demo/1"
  target_group        = "targetgroup/demo/1"
  cluster_name        = "demo"
  service_name        = "demo"
  service_arn         = "arn:aws:ecs:us-east-1:123456789012:service/demo/demo"
  database_enabled    = true
  database_identifier = "demo"
}

run "pages_need_both_windows" {
  command = plan

  assert {
    condition     = aws_cloudwatch_composite_alarm.burn["availability-fast"].alarm_rule == "ALARM(\"demo-availability-fast-long\") AND ALARM(\"demo-availability-fast-short\")"
    error_message = "A page needs the long and the short window."
  }

  assert {
    condition = alltrue([for name, page in aws_cloudwatch_composite_alarm.burn :
      alltrue([for w in ["long", "short"] : contains(
        concat(values(aws_cloudwatch_metric_alarm.availability)[*].alarm_name, values(aws_cloudwatch_metric_alarm.latency)[*].alarm_name),
        "demo-${name}-${w}"
      )])
    ])
    error_message = "Every page must refer to alarms that exist."
  }
}

run "every_alert_links_to_a_runbook_that_exists" {
  command = plan

  assert {
    condition = alltrue([for d in concat(values(aws_cloudwatch_composite_alarm.burn)[*].alarm_description, [aws_cloudwatch_metric_alarm.no_healthy_tasks.alarm_description]) :
      fileexists("${path.module}/../../docs/runbooks/${regex("runbooks/([a-z-]+\\.md)$", d)[0]}")
    ])
    error_message = "An alert points to a missing runbook."
  }
}

run "works_without_a_database" {
  command = plan

  variables {
    database_enabled    = false
    database_identifier = null
  }

  assert {
    condition     = length(aws_db_event_subscription.this) == 0
    error_message = "There is no database to watch."
  }
}

run "rejects_a_perfect_slo" {
  command = plan

  variables {
    slo = { availability = 100, latency = 99, latency_ms = 1000 }
  }

  expect_failures = [var.slo]
}

run "rejects_an_slo_whose_fast_alert_cannot_fire" {
  command = plan

  variables {
    slo = { availability = 99.9, latency = 90, latency_ms = 1000 }
  }

  expect_failures = [var.slo]
}
