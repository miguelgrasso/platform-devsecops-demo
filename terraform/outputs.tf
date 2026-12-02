# Valores que necesitaría el pipeline para usar estos recursos.

output "ecr_repository_url" {
  description = "URL del repositorio ECR (para docker push)."
  value       = aws_ecr_repository.app.repository_url
}

output "pipeline_role_arn" {
  description = "ARN del rol que asumiría GitHub Actions vía OIDC."
  value       = aws_iam_role.pipeline.arn
}