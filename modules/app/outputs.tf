output "url" {
  value = module.service.url
}

output "cluster_name" {
  value = module.service.cluster_name
}

output "service_name" {
  value = module.service.service_name
}

output "task_role_name" {
  description = "Attach policies here to give the app access to other AWS services."
  value       = module.service.task_role_name
}

output "log_group_name" {
  value = module.service.log_group_name
}

output "kms_key_arn" {
  description = "Encrypt your own secrets with this key. Null unless the profile uses a customer-managed key, as regulated does. Tasks can read only secrets that use it."
  value       = local.kms_key_arn
}

output "settings" {
  description = "Profile values in effect after overrides."
  value       = local.settings

  # Checked here, because AWS refuses it only after most of the environment exists.
  precondition {
    condition     = !var.database || local.settings.vpc_encryption != "enforce" || !startswith(local.settings.db_instance_class, "db.t")
    error_message = "AWS cannot enforce encryption on t-class databases. Use db.m7g.large or similar, or set vpc_encryption to monitor."
  }
}

output "dashboard_url" {
  value = one(module.monitoring[*].dashboard_url)
}
