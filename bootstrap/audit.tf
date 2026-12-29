# Records who changed what in this AWS account, in every region. The first trail is free; storage is not.
# Off by default, because an account often has one already.
locals {
  trail_name   = "golden-path-audit"
  trail_arn    = "arn:aws:cloudtrail:${var.region}:${data.aws_caller_identity.current.account_id}:trail/${local.trail_name}"
  audit_bucket = "golden-path-audit-${data.aws_caller_identity.current.account_id}-${var.region}"

  # Denied to the pipeline and to every app, so neither can hide what it did.
  audit_changes = [
    "cloudtrail:DeleteTrail",
    "cloudtrail:PutEventSelectors",
    "cloudtrail:StopLogging",
    "cloudtrail:UpdateTrail",
    "s3:DeleteBucket*",
    "s3:DeleteObject*",
    "s3:PutBucket*",
    "s3:PutLifecycleConfiguration",
    "s3:PutObject*",
  ]
}

# CloudTrail encrypts its files with S3-managed keys. They hold AWS activity, not application data.
#trivy:ignore:AWS-0132
resource "aws_s3_bucket" "audit" {
  count = var.audit_trail ? 1 : 0

  bucket = local.audit_bucket
}

resource "aws_s3_bucket_versioning" "audit" {
  count = var.audit_trail ? 1 : 0

  bucket = aws_s3_bucket.audit[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "audit" {
  count = var.audit_trail ? 1 : 0

  bucket                  = aws_s3_bucket.audit[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "audit" {
  count = var.audit_trail ? 1 : 0

  bucket = aws_s3_bucket.audit[0].id

  rule {
    id     = "expire"
    status = "Enabled"

    filter {}

    expiration {
      days = 2192 # Six years.
    }
  }
}

data "aws_iam_policy_document" "audit" {
  count = var.audit_trail ? 1 : 0

  statement {
    sid       = "TrailChecksBucket"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.audit[0].arn]

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid       = "TrailWrites"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.audit[0].arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid       = "RequireTls"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.audit[0].arn, "${aws_s3_bucket.audit[0].arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "audit" {
  count = var.audit_trail ? 1 : 0

  bucket = aws_s3_bucket.audit[0].id
  policy = data.aws_iam_policy_document.audit[0].json

  depends_on = [aws_s3_bucket_public_access_block.audit]
}

# File validation lets you prove that no log was changed or removed.
#trivy:ignore:AWS-0015
resource "aws_cloudtrail" "audit" {
  count = var.audit_trail ? 1 : 0

  name                       = local.trail_name
  s3_bucket_name             = aws_s3_bucket.audit[0].id
  is_multi_region_trail      = true
  enable_log_file_validation = true

  depends_on = [aws_s3_bucket_policy.audit]
}
