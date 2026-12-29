variable "name" {
  description = "Prefix for resource names, and the database identifier."
  type        = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  description = "Subnets in at least two AZs, with no internet route."
  type        = list(string)
}

variable "client_security_group_id" {
  description = "The only security group allowed to connect."
  type        = string
}

variable "database_name" {
  type    = string
  default = "app"
}

variable "engine_version" {
  description = "PostgreSQL major version. AWS applies minor versions in the maintenance window."
  type        = string
  default     = "17"
}

variable "instance_class" {
  type = string
}

variable "multi_az" {
  description = "Keep a standby in a second AZ with automatic failover."
  type        = bool
}

variable "allocated_storage_gb" {
  type    = number
  default = 20
}

variable "max_storage_gb" {
  description = "Storage grows by itself up to this limit."
  type        = number
  default     = 100
}

variable "backup_retention_days" {
  type = number
}

variable "deletion_protection" {
  description = "Block deletion and keep a final snapshot."
  type        = bool
}

variable "password_version" {
  description = "Raise by one to rotate the password."
  type        = number
  default     = 1
}

variable "log_retention_days" {
  type = number
}

variable "audit_logs" {
  description = "Log connections and changes to tables and permissions."
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "Encrypts logs and stored data. Null uses AWS-managed keys."
  type        = string
  default     = null
}
