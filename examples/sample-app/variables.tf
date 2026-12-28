variable "region" {
  type    = string
  default = "us-east-1"
}

variable "profile" {
  type    = string
  default = "dev"
}

variable "image" {
  description = "Image pushed to the repository that bootstrap created."
  type        = string
}

variable "domain" {
  type = object({
    name    = string
    zone_id = string
  })
  default = null
}

variable "overrides" {
  description = "See overrides in modules/app."
  type        = any
  default     = {}
}

variable "permissions_boundary_arn" {
  description = "From the bootstrap output. Required when GitHub Actions deploys."
  type        = string
  default     = null
}

variable "alert_email" {
  type    = string
  default = null
}
