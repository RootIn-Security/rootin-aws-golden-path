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
}

variable "github_repository" {
  description = "Repository allowed to plan from pull requests and deploy from main. Null leaves GitHub without access."
  type = object({
    owner    = string
    owner_id = number
    name     = string
    id       = number
  })
  default = null
}
