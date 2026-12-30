mock_provider "aws" {}

variables {
  name                     = "demo"
  vpc_id                   = "vpc-1"
  subnet_ids               = ["subnet-1", "subnet-2"]
  client_security_group_id = "sg-1"
  instance_class           = "db.t4g.small"
  multi_az                 = true
  backup_retention_days    = 14
  log_retention_days       = 30
}

run "production_is_protected" {
  command = plan

  variables {
    deletion_protection = true
  }

  assert {
    condition     = aws_db_instance.this.storage_encrypted && !aws_db_instance.this.publicly_accessible
    error_message = "The database must be encrypted and private."
  }

  assert {
    condition     = aws_db_instance.this.deletion_protection && !aws_db_instance.this.skip_final_snapshot
    error_message = "Deleting production data must be blocked and leave a snapshot."
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.client.cidr_ipv4 == null
    error_message = "Only the app's security group may connect."
  }
}

run "dev_tears_down_in_one_command" {
  command = plan

  variables {
    deletion_protection = false
  }

  assert {
    condition     = aws_db_instance.this.skip_final_snapshot && aws_secretsmanager_secret.password.recovery_window_in_days == 0
    error_message = "Teardown must not leave a snapshot or a secret behind."
  }
}

run "audit_logs_leave_out_personal_data" {
  command = plan

  variables {
    deletion_protection = true
    audit_logs          = true
    kms_key_arn         = "arn:aws:kms:us-east-1:123456789012:key/demo"
  }

  assert {
    condition     = { for p in aws_db_parameter_group.this.parameter : p.name => p.value }["log_statement"] == "ddl"
    error_message = "Logging ordinary queries would copy personal data into the logs."
  }

  assert {
    condition     = { for p in aws_db_parameter_group.this.parameter : p.name => p.value }["log_error_verbosity"] == "terse"
    error_message = "By default, errors about a rejected row copy the row into the logs."
  }

  assert {
    condition     = aws_db_instance.this.kms_key_id == var.kms_key_arn && aws_cloudwatch_log_group.postgresql.kms_key_id == var.kms_key_arn && aws_secretsmanager_secret.password.kms_key_id == var.kms_key_arn
    error_message = "The database, its logs and its password must use the given key."
  }

  assert {
    condition     = !aws_db_instance.this.delete_automated_backups
    error_message = "Backups must outlive a deleted production database."
  }
}
