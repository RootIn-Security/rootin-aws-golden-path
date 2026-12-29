variable "name" {
  description = "Prefix for resource names."
  type        = string
}

variable "cidr" {
  description = "VPC address range. A /16 leaves room for every subnet."
  type        = string
  default     = "10.0.0.0/16"
}

variable "az_count" {
  description = "Availability Zones to use. The load balancer and database subnet group need at least two."
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 4
    error_message = "az_count must be between 2 and 4."
  }
}

variable "nat_enabled" {
  description = "Run tasks in private subnets behind one NAT gateway per AZ. When false, tasks use public subnets and public IPs."
  type        = bool
}

variable "flow_logs_enabled" {
  description = "Record VPC traffic metadata in CloudWatch Logs."
  type        = bool
}

variable "log_retention_days" {
  type = number
}

variable "permissions_boundary_arn" {
  description = "Policy that caps what the roles created here can ever do. Null for none."
  type        = string
  default     = null
}

variable "vpc_encryption" {
  description = "Encrypt traffic inside the VPC in hardware. off, monitor, or enforce, which also blocks resources that cannot."
  type        = string
  default     = "off"
}

variable "kms_key_arn" {
  description = "Encrypts logs and stored data. Null uses AWS-managed keys."
  type        = string
  default     = null
}
