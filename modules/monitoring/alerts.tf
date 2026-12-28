data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # Google SRE Workbook, multiwindow burn rates for a 30-day SLO.
  # The long window proves the problem matters. The short one proves it is still happening.
  # fast: 2% of the month's error budget gone in an hour. slow: 5% gone in six hours.
  windows = {
    fast-long  = { seconds = 3600, burn_rate = 14.4 }
    fast-short = { seconds = 300, burn_rate = 14.4 }
    slow-long  = { seconds = 21600, burn_rate = 6 }
    slow-short = { seconds = 1800, burn_rate = 6 }
  }

  # Below this many bad requests in a window, stay quiet. One failure at night should not page.
  min_bad_requests = 5

  availability_budget = (100 - var.slo.availability) / 100
  latency_budget      = (100 - var.slo.latency) / 100

  pages = {
    availability-fast = { runbook = "database-down.md", text = "Server errors are using up the monthly error budget fast. Act now." }
    availability-slow = { runbook = "database-down.md", text = "Server errors are steadily using up the monthly error budget. Act today." }
    latency-fast      = { runbook = "high-latency.md", text = "Slow responses are using up the monthly error budget fast. Act now." }
    latency-slow      = { runbook = "high-latency.md", text = "Slow responses are steadily using up the monthly error budget. Act today." }
  }
}

resource "aws_cloudwatch_metric_alarm" "availability" {
  for_each = local.windows

  alarm_name          = "${var.name}-availability-${each.key}"
  alarm_description   = "Input to the ${var.name} availability alerts. Does not notify by itself."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = each.value.burn_rate
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "burn_rate"
    label       = "Burn rate"
    return_data = true

    # RequestCount leaves out requests that found no healthy task, so those are added back.
    expression = "IF(elb + app >= ${local.min_bad_requests}, (elb + app) / (requests + elb) / ${local.availability_budget}, 0)"
  }

  dynamic "metric_query" {
    for_each = {
      requests = "RequestCount"
      elb      = "HTTPCode_ELB_5XX_Count"
      app      = "HTTPCode_Target_5XX_Count"
    }

    content {
      id         = metric_query.key
      expression = "FILL(${metric_query.key}_raw, 0)"
    }
  }

  dynamic "metric_query" {
    for_each = {
      requests = "RequestCount"
      elb      = "HTTPCode_ELB_5XX_Count"
      app      = "HTTPCode_Target_5XX_Count"
    }

    content {
      id = "${metric_query.key}_raw"

      metric {
        namespace   = "AWS/ApplicationELB"
        metric_name = metric_query.value
        stat        = "Sum"
        period      = each.value.seconds
        dimensions  = { LoadBalancer = var.load_balancer }
      }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "latency" {
  for_each = local.windows

  alarm_name          = "${var.name}-latency-${each.key}"
  alarm_description   = "Input to the ${var.name} latency alerts. Does not notify by itself."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = each.value.burn_rate
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "burn_rate"
    label       = "Burn rate"
    return_data = true
    expression  = "IF(requests * (100 - within) / 100 >= ${local.min_bad_requests}, (100 - within) / 100 / ${local.latency_budget}, 0)"
  }

  metric_query {
    id = "requests"

    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "RequestCount"
      stat        = "Sum"
      period      = each.value.seconds
      dimensions  = { LoadBalancer = var.load_balancer }
    }
  }

  # Percent of responses that started within the target time.
  metric_query {
    id = "within"

    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "TargetResponseTime"
      stat        = "PR(:${var.slo.latency_ms / 1000})"
      period      = each.value.seconds
      dimensions  = { LoadBalancer = var.load_balancer }
    }
  }
}

resource "aws_cloudwatch_composite_alarm" "burn" {
  for_each = local.pages

  alarm_name        = "${var.name}-${each.key}-burn"
  alarm_description = "${each.value.text} Runbook: ${var.runbook_url}/${each.value.runbook}"
  alarm_rule        = "ALARM(\"${var.name}-${each.key}-long\") AND ALARM(\"${var.name}-${each.key}-short\")"
  alarm_actions     = [aws_sns_topic.alerts.arn]
  ok_actions        = [aws_sns_topic.alerts.arn]

  depends_on = [
    aws_cloudwatch_metric_alarm.availability,
    aws_cloudwatch_metric_alarm.latency,
  ]
}

# Catches a full outage even with no traffic. With traffic, the availability alert is faster.
resource "aws_cloudwatch_metric_alarm" "no_healthy_tasks" {
  alarm_name          = "${var.name}-no-healthy-tasks"
  alarm_description   = "Nothing can serve traffic. Act now. Runbook: ${var.runbook_url}/failed-deploy.md"
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  evaluation_periods  = 3
  period              = 60
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HealthyHostCount"
  statistic           = "Maximum"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]

  # With no tasks left the metric stops, so losing the data must notify too. That takes about
  # ten minutes. Counting gaps as zero is faster, but a new load balancer reports nothing until
  # its first request, so every first deployment would send a false alert.
  treat_missing_data        = "missing"
  insufficient_data_actions = [aws_sns_topic.alerts.arn]

  dimensions = {
    LoadBalancer = var.load_balancer
    TargetGroup  = var.target_group
  }
}

# A rolled-back release causes no errors for users, so no SLO alert would mention it.
resource "aws_cloudwatch_event_rule" "failed_deploy" {
  name        = "${var.name}-failed-deploy"
  description = "ECS gave up on a new version"

  event_pattern = jsonencode({
    source      = ["aws.ecs"]
    detail-type = ["ECS Deployment State Change"]
    resources   = [var.service_arn]
    detail      = { eventName = ["SERVICE_DEPLOYMENT_FAILED"] }
  })
}

resource "aws_cloudwatch_event_target" "failed_deploy" {
  rule = aws_cloudwatch_event_rule.failed_deploy.name
  arn  = aws_sns_topic.alerts.arn

  input_transformer {
    input_paths    = { reason = "$.detail.reason" }
    input_template = "\"${var.name}: a release failed and ECS is returning to the last good version. Reason: <reason> Runbook: ${var.runbook_url}/failed-deploy.md\""
  }

  depends_on = [aws_sns_topic_policy.alerts]
}

resource "aws_db_event_subscription" "this" {
  count = var.database_enabled ? 1 : 0

  name             = "${var.name}-database"
  sns_topic        = aws_sns_topic.alerts.arn
  source_type      = "db-instance"
  source_ids       = [var.database_identifier]
  event_categories = ["availability", "failover", "failure", "low storage", "recovery"]

  depends_on = [aws_sns_topic_policy.alerts]
}

# Messages hold alert text, not user data. CloudWatch cannot publish through the AWS-managed
# SNS key, so encryption needs a customer-managed key, planned for the regulated profile.
#trivy:ignore:AWS-0095
resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

data "aws_iam_policy_document" "alerts" {
  statement {
    sid       = "AlarmsAndDatabaseEvents"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com", "events.rds.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "DeploymentEvents"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_cloudwatch_event_rule.failed_deploy.arn]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts.json
}

resource "aws_sns_topic_subscription" "email" {
  count = var.alert_email == null ? 0 : 1

  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}
