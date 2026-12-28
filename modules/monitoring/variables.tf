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
    # A burn rate of 14.4 is only possible when the budget is at most 1/14.4, about 6.9%.
    condition     = min(var.slo.availability, var.slo.latency) >= 94 && max(var.slo.availability, var.slo.latency) < 100
    error_message = "Targets must be from 94 to below 100. At 100 there is no error budget, and below 94 the fast alert can never fire."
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
