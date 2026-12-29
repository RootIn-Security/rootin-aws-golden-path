variable "region" {
  type    = string
  default = "us-east-1"
}

variable "alert_email" {
  description = "Receives the budget alerts."
  type        = string
}

variable "monthly_budget_usd" {
  description = "Alerts at 50% and 90% spent, and when the month is forecast to go over."
  type        = number
  default     = 50
}

variable "repositories" {
  description = "One container repository per app."
  type        = set(string)
  default     = ["sample-app"]

  validation {
    condition     = alltrue([for app in var.repositories : can(regex("^[a-z][a-z0-9-]{0,20}[a-z0-9]$", app))])
    error_message = "Each name must match the app's name: 2-22 lowercase letters, digits or hyphens."
  }

  # AWS access is limited by name, so one app's name must not look like part of another's.
  validation {
    condition = alltrue(flatten([
      for a in var.repositories : [for b in var.repositories : !startswith(b, "${a}-")]
    ]))
    error_message = "No name may be another name plus a hyphen, such as clinic and clinic-web."
  }
}

variable "github_repository" {
  description = "Your copy of this repository, whose own pipelines deploy the sample app. Null leaves it without access."
  type = object({
    owner    = string
    owner_id = number
    name     = string
    id       = number
  })
  default = null
}

variable "app_repositories" {
  description = "Apps deployed from their own GitHub repositories: app name to repository. Each may plan from pull requests and deploy from main, for that app only."
  type = map(object({
    owner    = string
    owner_id = number
    name     = string
    id       = number
  }))
  default = {}

  validation {
    condition     = alltrue([for app in keys(var.app_repositories) : contains(var.repositories, app)])
    error_message = "Every app here must also be in repositories."
  }

  validation {
    condition     = var.github_repository == null || !contains(keys(var.app_repositories), "sample-app")
    error_message = "sample-app is already deployed by github_repository."
  }
}

variable "audit_trail" {
  description = "Create a CloudTrail trail that keeps six years of account activity. Turn on for regulated apps, unless the account already has one."
  type        = bool
  default     = false
}
