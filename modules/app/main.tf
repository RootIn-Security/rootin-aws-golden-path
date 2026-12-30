locals {
  profiles = {
    dev = {
      nat_enabled           = false
      waf_enabled           = false
      monitoring_enabled    = false
      waf_rate_limit        = 2000
      waf_count_rules       = []
      flow_logs_enabled     = false
      container_insights    = false
      log_retention_days    = 7
      cpu                   = 256
      memory                = 512
      min_tasks             = 1
      max_tasks             = 2
      on_demand_base        = 0
      on_demand_weight      = 0
      db_instance_class     = "db.t4g.micro"
      db_multi_az           = false
      backup_retention_days = 1
      deletion_protection   = false
      customer_key          = false
      access_logs_enabled   = false
      vpc_encryption        = "off"
      db_audit_logs         = false
      spot_enabled          = true
    }

    standard = {
      nat_enabled           = true
      waf_enabled           = true
      monitoring_enabled    = true
      waf_rate_limit        = 2000
      waf_count_rules       = []
      flow_logs_enabled     = true
      container_insights    = true
      log_retention_days    = 30
      cpu                   = 512
      memory                = 1024
      min_tasks             = 2
      max_tasks             = 10
      on_demand_base        = 2
      on_demand_weight      = 1
      db_instance_class     = "db.t4g.small"
      db_multi_az           = true
      backup_retention_days = 14
      deletion_protection   = true
      customer_key          = false
      access_logs_enabled   = true
      vpc_encryption        = "off"
      db_audit_logs         = false
      spot_enabled          = true
    }

    # What each value supports: docs/hipaa.md
    regulated = {
      nat_enabled           = true
      waf_enabled           = true
      monitoring_enabled    = true
      waf_rate_limit        = 2000
      waf_count_rules       = []
      flow_logs_enabled     = true
      container_insights    = true
      log_retention_days    = 2192 # Six years.
      cpu                   = 512
      memory                = 1024
      min_tasks             = 2
      max_tasks             = 10
      on_demand_base        = 2
      on_demand_weight      = 1
      db_instance_class     = "db.m7g.large" # The smallest Graviton class that vpc_encryption can enforce.
      db_multi_az           = true
      backup_retention_days = 35
      deletion_protection   = true
      customer_key          = true
      access_logs_enabled   = true
      vpc_encryption        = "enforce"
      db_audit_logs         = true
      spot_enabled          = false
    }
  }

  name     = "${var.name}-${var.profile}"
  settings = merge(local.profiles[var.profile], { for k, v in var.overrides : k => v if v != null })

  kms_key_arn = one(aws_kms_key.this[*].arn)
}

module "network" {
  source = "../network"

  name               = local.name
  nat_enabled        = local.settings.nat_enabled
  flow_logs_enabled  = local.settings.flow_logs_enabled
  log_retention_days = local.settings.log_retention_days

  vpc_encryption = local.settings.vpc_encryption
  kms_key_arn    = local.kms_key_arn

  permissions_boundary_arn = var.permissions_boundary_arn
}

# Lives here because both the service and the database refer to it.
resource "aws_security_group" "task" {
  name_prefix = "${local.name}-task-"
  description = "App tasks"
  vpc_id      = module.network.vpc_id

  tags = { Name = "${local.name}-task" }

  lifecycle {
    create_before_destroy = true
  }
}

# Apps call APIs and pull images whose addresses change, so ports are limited but destinations are not.
#trivy:ignore:AWS-0104
resource "aws_vpc_security_group_egress_rule" "task_internet" {
  for_each = { for port in var.egress_ports : tostring(port) => port }

  security_group_id = aws_security_group.task.id
  description       = "Outbound TCP ${each.key}"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
}

resource "aws_vpc_security_group_egress_rule" "task_database" {
  count = var.database ? 1 : 0

  security_group_id            = aws_security_group.task.id
  description                  = "PostgreSQL"
  referenced_security_group_id = module.database[0].security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

module "database" {
  source = "../database"
  count  = var.database ? 1 : 0

  name                     = local.name
  vpc_id                   = module.network.vpc_id
  subnet_ids               = module.network.data_subnet_ids
  client_security_group_id = aws_security_group.task.id
  instance_class           = local.settings.db_instance_class
  multi_az                 = local.settings.db_multi_az
  backup_retention_days    = local.settings.backup_retention_days
  deletion_protection      = local.settings.deletion_protection
  password_version         = var.db_password_version
  log_retention_days       = local.settings.log_retention_days
  audit_logs               = local.settings.db_audit_logs
  kms_key_arn              = local.kms_key_arn
}

module "service" {
  source = "../service"

  name                     = local.name
  vpc_id                   = module.network.vpc_id
  public_subnet_ids        = module.network.public_subnet_ids
  task_subnet_ids          = module.network.task_subnet_ids
  assign_public_ip         = !local.settings.nat_enabled
  task_security_group_id   = aws_security_group.task.id
  image                    = var.image
  port                     = var.port
  health_path              = var.health_path
  cpu                      = local.settings.cpu
  memory                   = local.settings.memory
  cpu_architecture         = var.cpu_architecture
  readonly_root_filesystem = var.readonly_root_filesystem
  environment              = merge(var.environment, var.database ? module.database[0].environment : {})
  secrets                  = merge(var.secrets, var.database ? { DB_PASSWORD = module.database[0].password_value_from } : {})
  secret_arns              = concat(values(var.secrets), module.database[*].password_secret_arn)
  min_tasks                = local.settings.min_tasks
  max_tasks                = local.settings.max_tasks

  # Low on purpose. CPU figures arrive minutes late, so scaling must start well before tasks are full.
  target_cpu_percent = 40

  on_demand_base           = local.settings.on_demand_base
  on_demand_weight         = local.settings.on_demand_weight
  spot_enabled             = local.settings.spot_enabled
  access_logs_enabled      = local.settings.access_logs_enabled
  kms_key_arn              = local.kms_key_arn
  container_insights       = local.settings.container_insights
  deletion_protection      = local.settings.deletion_protection
  domain                   = var.domain
  waf_enabled              = local.settings.waf_enabled
  waf_rate_limit           = local.settings.waf_rate_limit
  waf_count_rules          = local.settings.waf_count_rules
  permissions_boundary_arn = var.permissions_boundary_arn
  log_retention_days       = local.settings.log_retention_days

  # First deploy: tasks need their outbound rules before they start.
  depends_on = [
    aws_vpc_security_group_egress_rule.task_internet,
    aws_vpc_security_group_egress_rule.task_database,
  ]
}

module "monitoring" {
  source = "../monitoring"
  count  = local.settings.monitoring_enabled ? 1 : 0

  name                = local.name
  alert_email         = var.alert_email
  slo                 = var.slo
  runbook_url         = var.runbook_url
  load_balancer       = module.service.load_balancer_arn_suffix
  target_group        = module.service.target_group_arn_suffix
  cluster_name        = module.service.cluster_name
  service_name        = module.service.service_name
  service_arn         = module.service.service_arn
  database_enabled    = var.database
  database_identifier = one(module.database[*].identifier)
}
