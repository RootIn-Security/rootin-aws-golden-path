variable "name" {
  description = "Prefix for resource names."
  type        = string
}

variable "alert_email" {
  description = "Receives every alert, after confirming the subscription email. Null creates the topic without a subscriber."
  type        = string
}

variable "slo" {
  description = "Targets over 30 days. availability: percent of requests without a server error. latency: percent of responses that start within latency_ms."
  type = object({
    availability = number
    latency      = number
    latency_ms   = number
  })

  validation {
    condition     = var.slo.availability >= 90 && var.slo.availability < 100 && var.slo.latency >= 50 && var.slo.latency < 100
    error_message = "availability must be from 90 to below 100, and latency from 50 to below 100. A target of 100 leaves no error budget."
  }
}

variable "runbook_url" {
  description = "Folder that holds the runbooks. Every alert links to one."
  type        = string
}

variable "load_balancer" {
  description = "ARN suffix of the load balancer."
  type        = string
}

variable "target_group" {
  description = "ARN suffix of the target group."
  type        = string
}

variable "cluster_name" {
  type = string
}

variable "service_name" {
  type = string
}

variable "service_arn" {
  type = string
}

variable "database_enabled" {
  type = bool
}

variable "database_identifier" {
  type    = string
  default = null
}
