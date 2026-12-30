variable "name" {
  description = "Prefix for resource names."
  type        = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "task_subnet_ids" {
  type = list(string)
}

variable "assign_public_ip" {
  type = bool
}

variable "task_security_group_id" {
  type = string
}

variable "image" {
  type = string
}

variable "port" {
  type = number
}

variable "health_path" {
  type = string
}

variable "cpu" {
  type = number
}

variable "memory" {
  type = number
}

variable "cpu_architecture" {
  type = string
}

variable "readonly_root_filesystem" {
  type = bool
}

variable "environment" {
  type = map(string)
}

variable "secrets" {
  description = "Environment variable name to ECS valueFrom reference."
  type        = map(string)
}

variable "secret_arns" {
  description = "Secrets the ECS agent may read to start the task."
  type        = list(string)
}

variable "min_tasks" {
  type = number
}

variable "max_tasks" {
  type = number
}

variable "target_cpu_percent" {
  type = number
}

variable "on_demand_base" {
  description = "Tasks always kept on regular Fargate before Spot is used."
  type        = number
}

variable "on_demand_weight" {
  description = "Share of tasks above the base on regular Fargate. Zero means all Spot."
  type        = number
}

variable "container_insights" {
  type = bool
}

variable "deletion_protection" {
  type = bool
}

variable "domain" {
  type = object({
    name    = string
    zone_id = string
  })
}

variable "log_retention_days" {
  type = number
}

variable "permissions_boundary_arn" {
  description = "Policy that caps what the roles created here can ever do. Null for none."
  type        = string
  default     = null
}

variable "waf_enabled" {
  type = bool
}

variable "waf_rate_limit" {
  description = "Requests one IP address may send in five minutes before it is blocked."
  type        = number
}

variable "waf_count_rules" {
  description = "Rules of AWSManagedRulesCommonRuleSet that only count matches instead of blocking them."
  type        = set(string)
  default     = []

  # AWS ignores a name it doesn't know, so a typo would leave the rule blocking.
  validation {
    condition = length(setsubtract(var.waf_count_rules, [
      "CrossSiteScripting_BODY", "CrossSiteScripting_COOKIE", "CrossSiteScripting_QUERYARGUMENTS", "CrossSiteScripting_URIPATH",
      "EC2MetaDataSSRF_BODY", "EC2MetaDataSSRF_COOKIE", "EC2MetaDataSSRF_QUERYARGUMENTS", "EC2MetaDataSSRF_URIPATH",
      "GenericLFI_BODY", "GenericLFI_QUERYARGUMENTS", "GenericLFI_URIPATH",
      "GenericRFI_BODY", "GenericRFI_QUERYARGUMENTS", "GenericRFI_URIPATH",
      "NoUserAgent_HEADER", "RestrictedExtensions_QUERYARGUMENTS", "RestrictedExtensions_URIPATH",
      "SizeRestrictions_BODY", "SizeRestrictions_Cookie_HEADER", "SizeRestrictions_QUERYSTRING", "SizeRestrictions_URIPATH",
      "UserAgent_BadBots_HEADER",
    ])) == 0
    error_message = "waf_count_rules may only name rules of AWSManagedRulesCommonRuleSet, such as GenericLFI_BODY."
  }
}

variable "spot_enabled" {
  description = "Run tasks above the base mostly on Spot, which is cheaper but can be interrupted."
  type        = bool
  default     = true
}

variable "access_logs_enabled" {
  description = "Keep a record of every request in S3."
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "Encrypts logs and stored data. Null uses AWS-managed keys."
  type        = string
  default     = null
}
