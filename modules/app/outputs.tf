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

output "settings" {
  description = "Profile values in effect after overrides."
  value       = local.settings
}

output "dashboard_url" {
  value = one(module.monitoring[*].dashboard_url)
}
