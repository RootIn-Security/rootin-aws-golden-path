# Lets GitHub Actions use this account with short-lived credentials. No AWS keys are stored in GitHub.

locals {
  github  = var.github_repository == null ? [] : [var.github_repository]
  subject = one([for r in local.github : "repo:${r.owner}@${r.owner_id}/${r.name}@${r.id}"])

  account_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}"
  app_roles   = "${local.account_arn}:role/apps/*"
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
  count = length(local.github)

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_trust" {
  # Exact matches only. The numeric IDs stop anyone who later claims the same names.
  for_each = length(local.github) == 0 ? {} : {
    plan   = "${local.subject}:pull_request"
    deploy = "${local.subject}:ref:refs/heads/main"
  }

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
      values   = [each.value]
    }
  }
}

resource "aws_iam_role" "github" {
  for_each = data.aws_iam_policy_document.github_trust

  name                 = "golden-path-github-${each.key}"
  assume_role_policy   = each.value.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "github" {
  for_each = aws_iam_role.github

  role = each.value.name
  policy_arn = {
    plan   = "arn:aws:iam::aws:policy/ReadOnlyAccess"
    deploy = "arn:aws:iam::aws:policy/PowerUserAccess"
  }[each.key]
}

# Terraform re-reads the database password while planning. Only dev, so pull requests never see production.
data "aws_iam_policy_document" "github_plan" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:${var.region}:${data.aws_caller_identity.current.account_id}:secret:*-dev/db-password-*"]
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
  count = length(local.github)

  name   = "plan-dev"
  role   = aws_iam_role.github["plan"].id
  policy = data.aws_iam_policy_document.github_plan.json
}

# PowerUserAccess leaves out IAM. This adds back the little that app deployments need.
data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid = "GrantOnlyInsideTheBoundary"
    actions = [
      "iam:AttachRolePolicy",
      "iam:CreateRole",
      "iam:PutRolePermissionsBoundary",
      "iam:PutRolePolicy",
    ]
    resources = [local.app_roles]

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
    resources = [local.app_roles]
  }

  statement {
    sid       = "HandRolesToServices"
    actions   = ["iam:PassRole"]
    resources = [local.app_roles]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com", "vpc-flow-logs.amazonaws.com"]
    }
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
  count = length(local.github)

  name   = "deploy-apps"
  role   = aws_iam_role.github["deploy"].id
  policy = data.aws_iam_policy_document.github_deploy.json
}
