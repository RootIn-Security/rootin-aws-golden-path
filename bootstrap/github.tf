# Lets GitHub Actions use this account with short-lived credentials. No AWS keys are stored in GitHub.

locals {
  # Which GitHub repository deploys which app.
  app_repositories = merge(
    var.github_repository == null ? {} : { sample-app = var.github_repository },
    var.app_repositories,
  )

  # Two roles per app. The sample app's keep their original, shorter names.
  github = merge([
    for app, r in local.app_repositories : {
      for job in ["plan", "deploy"] : app == "sample-app" ? job : "${app}-${job}" => {
        app = app
        job = job
        # The numeric IDs stop anyone who later claims the same names.
        subject = "repo:${r.owner}@${r.owner_id}/${r.name}@${r.id}:${job == "plan" ? "pull_request" : "ref:refs/heads/main"}"
      }
    }
  ]...)
  github_plan   = { for key, role in local.github : key => role if role.job == "plan" }
  github_deploy = { for key, role in local.github : key => role if role.job == "deploy" }

  account_id = data.aws_caller_identity.current.account_id
  in_region  = "${var.region}:${local.account_id}"

  # What the pipelines of every other app may not touch. Names start with the app's name.
  app_resources = {
    for app in var.repositories : app => [
      "arn:aws:ecr:${local.in_region}:repository/${app}",
      "arn:aws:ecs:${local.in_region}:*/${app}-*",
      "arn:aws:rds:${local.in_region}:db:${app}-*",
      "arn:aws:secretsmanager:${local.in_region}:secret:${app}-*",
      "arn:aws:secretsmanager:${local.in_region}:secret:${app}/*",
      "${aws_s3_bucket.state.arn}/${app}/*",
    ]
  }
  off_limits = {
    for app in keys(local.app_repositories) : app => concat(
      ["${aws_s3_bucket.state.arn}/bootstrap/*"],
      flatten([for other, arns in local.app_resources : arns if other != app]),
    )
  }
}

# The most any app role may ever do, whatever policies are attached to it. Without this,
# a pipeline that can create roles could create an administrator.
data "aws_iam_policy_document" "boundary" {
  statement {
    sid         = "AnythingButIdentity"
    not_actions = ["iam:*", "organizations:*", "account:*", "sts:*"]
    resources   = ["*"]
  }

  statement {
    sid       = "NoTerraformState"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
  }

  statement {
    sid       = "NoTouchingTheAuditTrail"
    effect    = "Deny"
    actions   = local.audit_changes
    resources = [local.trail_arn, "arn:aws:s3:::${local.audit_bucket}", "arn:aws:s3:::${local.audit_bucket}/*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name        = "golden-path-app-boundary"
  description = "Upper limit for roles created by app deployments"
  policy      = data.aws_iam_policy_document.boundary.json
}

resource "aws_iam_openid_connect_provider" "github" {
  count = length(local.app_repositories) > 0 ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_trust" {
  for_each = local.github

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github[0].arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [each.value.subject] # Exact matches only.
    }
  }
}

resource "aws_iam_role" "github" {
  for_each = local.github

  name                 = "golden-path-github-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.github_trust[each.key].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "github" {
  for_each = local.github

  role = aws_iam_role.github[each.key].name
  policy_arn = {
    plan   = "arn:aws:iam::aws:policy/ReadOnlyAccess"
    deploy = "arn:aws:iam::aws:policy/PowerUserAccess"
  }[each.value.job]
}

# Terraform re-reads the app's secrets while planning. Only dev, so pull requests never see production.
data "aws_iam_policy_document" "github_plan" {
  for_each = local.github_plan

  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:${local.in_region}:secret:${each.value.app}-dev/*"]
  }

  statement {
    sid       = "NoOtherAppsState"
    effect    = "Deny"
    actions   = ["s3:GetObject*"]
    resources = [for arn in local.off_limits[each.value.app] : arn if startswith(arn, "arn:aws:s3:::")]
  }

  statement {
    actions   = ["secretsmanager:GetRandomPassword"]
    resources = ["*"]
  }

  # ReadOnlyAccess would also let a pull request read every app's logs.
  statement {
    sid           = "NoStoredRecords"
    effect        = "Deny"
    actions       = ["s3:GetObject", "s3:GetObjectVersion"]
    not_resources = ["${aws_s3_bucket.state.arn}/*"]
  }

  statement {
    sid       = "NoLogContents"
    effect    = "Deny"
    actions   = ["logs:FilterLogEvents", "logs:GetLogEvents", "logs:GetLogRecord", "logs:GetQueryResults", "logs:StartLiveTail", "logs:StartQuery", "logs:Unmask"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github_plan" {
  for_each = local.github_plan

  name   = "plan-dev"
  role   = aws_iam_role.github[each.key].id
  policy = data.aws_iam_policy_document.github_plan[each.key].json
}

moved {
  from = aws_iam_role_policy.github_plan[0]
  to   = aws_iam_role_policy.github_plan["plan"]
}

# PowerUserAccess leaves out IAM. This adds back the little that app deployments need.
data "aws_iam_policy_document" "github_deploy" {
  for_each = local.github_deploy

  statement {
    sid = "GrantOnlyInsideTheBoundary"
    actions = [
      "iam:AttachRolePolicy",
      "iam:CreateRole",
      "iam:PutRolePermissionsBoundary",
      "iam:PutRolePolicy",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/apps/${each.value.app}-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary.arn]
    }
  }

  statement {
    sid = "ManageAppRoles"
    actions = [
      "iam:DeleteRole",
      "iam:DeleteRolePolicy",
      "iam:DetachRolePolicy",
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
      "iam:ListRolePolicies",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/apps/${each.value.app}-*"]
  }

  statement {
    sid       = "HandRolesToServices"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/apps/${each.value.app}-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com", "vpc-flow-logs.amazonaws.com"]
    }
  }

  # Stops mistakes and the most direct harm between apps. It is not full isolation: apps that
  # must not trust each other belong in separate AWS accounts.
  statement {
    sid    = "NoOtherApps"
    effect = "Deny"
    actions = [
      "ecr:BatchDeleteImage",
      "ecr:CompleteLayerUpload",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
      "ecs:*",
      "rds:*",
      "s3:*Object*",
      "secretsmanager:*",
    ]
    resources = local.off_limits[each.value.app]
  }

  statement {
    sid    = "ProtectBootstrapStorage"
    effect = "Deny"
    actions = [
      "s3:DeleteBucket",
      "s3:DeleteBucketPolicy",
      "s3:DeleteObjectVersion",
      "s3:PutBucketPolicy",
      "s3:PutBucketPublicAccessBlock",
      "s3:PutBucketVersioning",
      "s3:PutLifecycleConfiguration",
    ]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
  }

  statement {
    sid       = "ProtectAuditTrail"
    effect    = "Deny"
    actions   = local.audit_changes
    resources = [local.trail_arn, "arn:aws:s3:::${local.audit_bucket}", "arn:aws:s3:::${local.audit_bucket}/*"]
  }

  statement {
    sid    = "ProtectImages"
    effect = "Deny"
    actions = [
      "ecr:DeleteRepository",
      "ecr:PutImageTagMutability",
      "ecr:SetRepositoryPolicy",
    ]
    resources = [for r in aws_ecr_repository.app : r.arn]
  }

  statement {
    sid       = "ProtectBudgetAlerts"
    effect    = "Deny"
    actions   = ["budgets:ModifyBudget"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  for_each = local.github_deploy

  name   = "deploy-apps"
  role   = aws_iam_role.github[each.key].id
  policy = data.aws_iam_policy_document.github_deploy[each.key].json
}

moved {
  from = aws_iam_role_policy.github_deploy[0]
  to   = aws_iam_role_policy.github_deploy["deploy"]
}
