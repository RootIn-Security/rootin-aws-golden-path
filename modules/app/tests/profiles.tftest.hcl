# Runs against a mocked AWS provider: no account, no credentials, no cost.
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  name  = "demo"
  image = "example.com/demo:v1"
}

run "dev_is_cheap" {
  command = plan

  variables {
    profile  = "dev"
    database = true
  }

  assert {
    condition     = !output.settings.nat_enabled && !output.settings.db_multi_az && !output.settings.deletion_protection
    error_message = "dev must have no NAT gateway, no standby database and no deletion protection."
  }
}

run "standard_survives_an_az" {
  command = plan

  variables {
    profile  = "standard"
    database = true
    domain   = { name = "app.example.com", zone_id = "Z123" }
  }

  assert {
    condition     = output.settings.nat_enabled && output.settings.db_multi_az && output.settings.min_tasks >= 2 && output.settings.on_demand_base >= 2
    error_message = "standard must run at least two on-demand tasks and a standby database."
  }

  assert {
    condition     = output.url == "https://app.example.com"
    error_message = "standard must be served over HTTPS."
  }

  assert {
    condition     = output.settings.waf_enabled
    error_message = "standard must have a WAF."
  }

  assert {
    condition     = length(module.monitoring) == 1
    error_message = "standard must be monitored."
  }
}

run "works_without_a_database" {
  command = plan

  variables {
    profile = "dev"
  }

  assert {
    condition     = length(module.database) == 0
    error_message = "No database was requested."
  }
}

run "no_key_of_its_own_in_dev" {
  command = plan

  variables {
    profile = "dev"
  }

  assert {
    condition     = output.kms_key_arn == null
    error_message = "Without a customer-managed key, the output must be null, so secrets use the AWS-managed one."
  }
}

run "overrides_change_only_what_is_set" {
  command = plan

  variables {
    profile   = "dev"
    overrides = { max_tasks = 5 }
  }

  assert {
    condition     = output.settings.max_tasks == 5 && output.settings.min_tasks == 1
    error_message = "max_tasks should change and min_tasks should keep the profile value."
  }
}

run "standard_requires_a_domain" {
  command = plan

  variables {
    profile = "standard"
  }

  expect_failures = [var.profile]
}

run "rejects_unknown_profile" {
  command = plan

  variables {
    profile = "enterprise"
    domain  = { name = "app.example.com", zone_id = "Z123" }
  }

  expect_failures = [var.profile]
}

run "rejects_bad_name" {
  command = plan

  variables {
    name    = "Demo_App"
    profile = "dev"
  }

  expect_failures = [var.name]
}

run "regulated_is_strict" {
  command = plan

  variables {
    profile     = "regulated"
    image       = "example.com/demo@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    alert_email = "security@example.com"
    database    = true
    domain      = { name = "app.example.com", zone_id = "Z123" }
  }

  assert {
    condition     = output.settings.vpc_encryption == "enforce" && length(aws_kms_key.this) == 1 && aws_kms_key.this[0].enable_key_rotation
    error_message = "regulated must enforce encryption in transit and use its own rotating key."
  }

  assert {
    condition     = output.settings.db_multi_az && output.settings.deletion_protection && output.settings.backup_retention_days == 35
    error_message = "regulated must keep a standby, block deletion and hold backups for 35 days."
  }

  assert {
    condition     = output.settings.log_retention_days >= 2192 && output.settings.access_logs_enabled && output.settings.db_audit_logs && output.settings.flow_logs_enabled
    error_message = "regulated must record requests, database logins and network traffic, and keep them six years."
  }

  assert {
    condition     = !output.settings.spot_enabled && output.settings.waf_enabled && length(module.monitoring) == 1
    error_message = "regulated must avoid interruptible tasks, and have a WAF and monitoring."
  }
}

run "regulated_shares_its_key" {
  command = plan

  override_resource {
    target          = aws_kms_key.this
    override_during = plan
    values          = { arn = "arn:aws:kms:us-east-1:123456789012:key/demo" }
  }

  variables {
    profile     = "regulated"
    image       = "example.com/demo@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    alert_email = "security@example.com"
    domain      = { name = "app.example.com", zone_id = "Z123" }
  }

  assert {
    condition     = output.kms_key_arn == "arn:aws:kms:us-east-1:123456789012:key/demo"
    error_message = "Apps need the key's ARN to encrypt their own secrets."
  }
}

run "regulated_requires_a_digest_and_an_email" {
  command = plan

  variables {
    profile = "regulated"
    domain  = { name = "app.example.com", zone_id = "Z123" }
  }

  expect_failures = [var.profile]
}

run "enforced_encryption_needs_a_capable_database" {
  command = plan

  variables {
    profile     = "regulated"
    image       = "example.com/demo@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    alert_email = "security@example.com"
    database    = true
    domain      = { name = "app.example.com", zone_id = "Z123" }
    overrides   = { db_instance_class = "db.t4g.medium" }
  }

  expect_failures = [output.settings]
}
