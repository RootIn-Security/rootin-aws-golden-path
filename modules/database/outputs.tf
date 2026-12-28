output "security_group_id" {
  value = aws_security_group.this.id
}

output "environment" {
  description = "Connection settings for the app container."
  value = {
    DB_HOST = aws_db_instance.this.address
    DB_PORT = "5432"
    DB_NAME = aws_db_instance.this.db_name
    DB_USER = aws_db_instance.this.username
  }

  # Tasks must not start before the database accepts their connections.
  depends_on = [aws_vpc_security_group_ingress_rule.client]
}

output "password_secret_arn" {
  value = aws_secretsmanager_secret.password.arn
}

output "password_value_from" {
  description = "ECS secret reference pinned to one version, so a rotation rolls the tasks."
  value       = "${aws_secretsmanager_secret.password.arn}:::${aws_secretsmanager_secret_version.password.version_id}"
}

output "identifier" {
  value = aws_db_instance.this.identifier
}
