output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}

output "repository_urls" {
  value = { for name, repo in aws_ecr_repository.app : name => repo.repository_url }
}

output "permissions_boundary_arn" {
  value = aws_iam_policy.boundary.arn
}

output "github_role_arns" {
  value = { for name, role in aws_iam_role.github : name => role.arn }
}
