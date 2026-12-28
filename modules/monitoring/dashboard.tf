data "aws_region" "current" {}

locals {
  region = data.aws_region.current.region
  alb    = ["LoadBalancer", var.load_balancer]
  ecs    = ["ClusterName", var.cluster_name, "ServiceName", var.service_name]

  raw_requests = [
    concat(["AWS/ApplicationELB", "RequestCount"], local.alb, [{ id = "r", stat = "Sum", visible = false }]),
    concat(["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count"], local.alb, [{ id = "e", stat = "Sum", visible = false }]),
    concat(["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count"], local.alb, [{ id = "t", stat = "Sum", visible = false }]),
  ]
  raw_latency = [
    concat(["AWS/ApplicationELB", "TargetResponseTime"], local.alb, [{ id = "w", stat = "PR(:${var.slo.latency_ms / 1000})", visible = false }]),
  ]
  bad_ratio = "(FILL(e,0)+FILL(t,0))/(FILL(r,0)+FILL(e,0))"

  # One number for the whole SLO window, whatever range the viewer picks.
  scores = [
    { title = "Availability, 30 days (target ${var.slo.availability}%)", metrics = local.raw_requests, expression = "100*(1-${local.bad_ratio})" },
    { title = "Availability error budget left", metrics = local.raw_requests, expression = "100*(1-${local.bad_ratio}/${local.availability_budget})" },
    { title = "Within ${var.slo.latency_ms} ms, 30 days (target ${var.slo.latency}%)", metrics = local.raw_latency, expression = "w" },
    { title = "Latency error budget left", metrics = local.raw_latency, expression = "100*(1-(100-w)/100/${local.latency_budget})" },
  ]

  charts = concat([
    { title = "Requests and server errors", unit = "Requests per minute", metrics = [
      concat(["AWS/ApplicationELB", "RequestCount"], local.alb, [{ stat = "Sum", label = "Requests" }]),
      concat(["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count"], local.alb, [{ stat = "Sum", label = "App errors", color = "#d62728" }]),
      concat(["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count"], local.alb, [{ stat = "Sum", label = "Load balancer errors", color = "#ff7f0e" }]),
    ] },
    { title = "Response time", unit = "Seconds", metrics = [for p in ["p50", "p95", "p99"] :
      concat(["AWS/ApplicationELB", "TargetResponseTime"], local.alb, [{ stat = p, label = p }])
    ] },
    { title = "App CPU and memory", unit = "Percent", metrics = [
      concat(["AWS/ECS", "CPUUtilization"], local.ecs, [{ stat = "Average", label = "CPU" }]),
      concat(["AWS/ECS", "MemoryUtilization"], local.ecs, [{ stat = "Average", label = "Memory" }]),
    ] },
    { title = "Healthy tasks", unit = "Tasks", metrics = [
      ["AWS/ApplicationELB", "HealthyHostCount", "TargetGroup", var.target_group, "LoadBalancer", var.load_balancer, { stat = "Maximum", label = "Healthy" }],
      ["AWS/ApplicationELB", "UnHealthyHostCount", "TargetGroup", var.target_group, "LoadBalancer", var.load_balancer, { stat = "Maximum", label = "Unhealthy", color = "#d62728" }],
    ] },
    ], var.database_enabled ? [
    { title = "Database CPU", unit = "Percent", metrics = [
      ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.database_identifier, { stat = "Average", label = "CPU" }],
    ] },
    { title = "Database connections", unit = "Connections", metrics = [
      ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", var.database_identifier, { stat = "Maximum", label = "Connections" }],
    ] },
  ] : [])
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = var.name

  dashboard_body = jsonencode({
    widgets = concat(
      [for i, s in local.scores : {
        type = "metric", x = i * 6, y = 0, width = 6, height = 4
        properties = {
          title                = s.title
          region               = local.region
          view                 = "singleValue"
          start                = "-P30D"
          end                  = "P0D"
          setPeriodToTimeRange = true
          metrics              = concat([[{ expression = s.expression, label = "%", id = "score" }]], s.metrics)
        }
      }],
      [{
        type = "alarm", x = 0, y = 4, width = 24, height = 3
        properties = {
          title  = "Alerts"
          alarms = concat([for a in aws_cloudwatch_composite_alarm.burn : a.arn], [aws_cloudwatch_metric_alarm.no_healthy_tasks.arn])
        }
      }],
      [for i, c in local.charts : {
        type = "metric", x = (i % 2) * 12, y = 7 + floor(i / 2) * 6, width = 12, height = 6
        properties = {
          title   = c.title
          region  = local.region
          view    = "timeSeries"
          period  = 60
          metrics = c.metrics
          yAxis   = { left = { min = 0, label = c.unit, showUnits = false } }
        }
      }],
    )
  })
}
