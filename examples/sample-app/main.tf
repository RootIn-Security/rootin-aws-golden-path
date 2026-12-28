terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "golden-path"
      ManagedBy = "terraform"
      App       = "sample-app"
      Profile   = var.profile
    }
  }
}

module "app" {
  source = "../../modules/app"

  name     = "sample-app"
  profile  = var.profile
  image    = var.image
  domain   = var.domain
  database = true

  overrides                = var.overrides
  permissions_boundary_arn = var.permissions_boundary_arn
  alert_email              = var.alert_email
}

output "url" {
  value = module.app.url
}

output "dashboard_url" {
  value = module.app.dashboard_url
}
