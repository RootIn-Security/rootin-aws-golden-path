mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }

  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

variables {
  region       = "us-east-1"
  alert_email  = "you@example.com"
  repositories = ["sample-app", "clinic"]
}

run "no_access_by_default" {
  command = plan

  assert {
    condition     = length(aws_iam_role.github) == 0 && length(aws_iam_openid_connect_provider.github) == 0
    error_message = "GitHub must have no access until a repository is named."
  }
}

run "one_pair_of_roles_per_app" {
  command = plan

  override_resource {
    target          = aws_s3_bucket.state
    values          = { arn = "arn:aws:s3:::state" }
    override_during = plan
  }

  variables {
    github_repository = { owner = "me", owner_id = 1, name = "platform", id = 2 }
    app_repositories  = { clinic = { owner = "me", owner_id = 1, name = "clinic-web", id = 3 } }
  }

  assert {
    condition = { for key, role in aws_iam_role.github : key => role.name } == {
      plan          = "golden-path-github-plan"
      deploy        = "golden-path-github-deploy"
      clinic-plan   = "golden-path-github-clinic-plan"
      clinic-deploy = "golden-path-github-clinic-deploy"
    }
    error_message = "Each app needs its own plan and deploy roles, and the sample app keeps its names."
  }

  assert {
    condition = { for key, role in local.github : key => role.subject } == {
      plan          = "repo:me@1/platform@2:pull_request"
      deploy        = "repo:me@1/platform@2:ref:refs/heads/main"
      clinic-plan   = "repo:me@1/clinic-web@3:pull_request"
      clinic-deploy = "repo:me@1/clinic-web@3:ref:refs/heads/main"
    }
    error_message = "Pull requests may only plan, and only main may deploy."
  }

  assert {
    condition     = strcontains(aws_iam_role_policy_attachment.github["clinic-plan"].policy_arn, "ReadOnlyAccess")
    error_message = "Pull requests must be read-only."
  }

  assert {
    condition = (
      contains(local.off_limits["clinic"], "arn:aws:ecr:us-east-1:111122223333:repository/sample-app") &&
      !contains(local.off_limits["clinic"], "arn:aws:ecr:us-east-1:111122223333:repository/clinic")
    )
    error_message = "An app's pipeline must be kept out of other apps, and not out of its own."
  }
}

run "refuses_an_app_without_a_container_repository" {
  command = plan

  variables {
    app_repositories = { other = { owner = "me", owner_id = 1, name = "other", id = 4 } }
  }

  expect_failures = [var.app_repositories]
}

run "refuses_names_that_overlap" {
  command = plan

  variables {
    repositories = ["clinic", "clinic-web"]
  }

  expect_failures = [var.repositories]
}
