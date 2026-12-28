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
