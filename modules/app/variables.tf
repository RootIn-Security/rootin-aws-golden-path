variable "name" {
  description = "App name. Used in every resource name."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,20}[a-z0-9]$", var.name)) && !strcontains(var.name, "--")
    error_message = "name must be 2-22 lowercase letters, digits or single hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "profile" {
  description = "dev: cheapest, for demos and testing. standard: highly available, for production. regulated: standard with stricter encryption, logging and retention, for health or similar data."
  type        = string

  validation {
    condition     = contains(["dev", "standard", "regulated"], var.profile)
    error_message = "profile must be dev, standard or regulated."
  }

  validation {
    condition     = var.profile == "dev" || var.domain != null
    error_message = "The standard and regulated profiles serve HTTPS only, so they need a domain."
  }

  validation {
    condition     = var.profile != "regulated" || can(regex("@sha256:[0-9a-f]{64}$", var.image))
    error_message = "The regulated profile needs an image pinned by digest (repository@sha256:...), so you can prove what ran."
  }

  validation {
    condition     = var.profile != "regulated" || var.alert_email != null
    error_message = "The regulated profile needs alert_email: someone must hear about incidents."
  }
}

variable "image" {
  description = "Container image, including its tag or digest."
  type        = string
}

variable "port" {
  description = "Port the container listens on. Also passed to it as PORT."
  type        = number
  default     = 8080
}

variable "health_path" {
  description = "Path that returns 2xx when the container can serve traffic."
  type        = string
  default     = "/healthz"

  validation {
    condition     = startswith(var.health_path, "/")
    error_message = "health_path must start with a slash."
  }
}

variable "database" {
  description = "Create a PostgreSQL database and pass DB_HOST, DB_PORT, DB_NAME, DB_USER and DB_PASSWORD to the container."
  type        = bool
  default     = false
}

variable "domain" {
  description = "Public hostname and the Route 53 hosted zone that holds it. Turns on HTTPS. Optional for dev."
  type = object({
    name    = string
    zone_id = string
  })
  default = null
}

variable "environment" {
  description = "Extra environment variables. Not for secrets."
  type        = map(string)
  default     = {}
}

variable "secrets" {
  description = "Extra environment variables read from Secrets Manager: variable name to full secret ARN."
  type        = map(string)
  default     = {}
}

variable "egress_ports" {
  description = "TCP ports the app may reach on the internet."
  type        = set(number)
  default     = [443]

  validation {
    condition     = contains(var.egress_ports, 443)
    error_message = "egress_ports must include 443: tasks need it to pull images, read secrets and write logs."
  }
}

variable "cpu_architecture" {
  description = "Must match how the image was built. ARM64 costs less."
  type        = string
  default     = "X86_64"

  validation {
    condition     = contains(["X86_64", "ARM64"], var.cpu_architecture)
    error_message = "cpu_architecture must be X86_64 or ARM64."
  }
}

variable "readonly_root_filesystem" {
  description = "Only /tmp is writable. Turn off for images that must write elsewhere."
  type        = bool
  default     = true
}

variable "overrides" {
  description = "Replace single values from the profile. Anything left out keeps the profile's value."
  type = object({
    cpu                   = optional(number)
    memory                = optional(number)
    min_tasks             = optional(number)
    max_tasks             = optional(number)
    db_instance_class     = optional(string)
    backup_retention_days = optional(number)
    deletion_protection   = optional(bool)
    waf_enabled           = optional(bool)
    waf_rate_limit        = optional(number)
    waf_count_rules       = optional(set(string))
    monitoring_enabled    = optional(bool)
    vpc_encryption        = optional(string)
  })
  default = {}

  validation {
    condition     = contains(["off", "monitor", "enforce"], coalesce(var.overrides.vpc_encryption, "off"))
    error_message = "vpc_encryption must be off, monitor or enforce."
  }
}

variable "db_password_version" {
  description = "Raise by one to rotate the database password and restart the tasks with it."
  type        = number
  default     = 1
}

variable "permissions_boundary_arn" {
  description = "Policy that caps what the roles created here can ever do. Null for none."
  type        = string
  default     = null
}

variable "alert_email" {
  description = "Receives alerts. AWS sends a confirmation email first."
  type        = string
  default     = null
}

variable "slo" {
  description = "Service level objectives over 30 days. See modules/monitoring."
  type = object({
    availability = optional(number, 99.9)
    latency      = optional(number, 99)
    latency_ms   = optional(number, 1000)
  })
  default = {}
}

variable "runbook_url" {
  description = "Folder that holds your copy of the runbooks. Alerts link to it."
  type        = string
  default     = "https://github.com/RootIn-Security/rootin-aws-golden-path/blob/main/docs/runbooks"
}
