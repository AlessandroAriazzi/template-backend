# ================================================================
# OUTPUT — Modulo backend-infra (AWS)
# ================================================================

output "region" {
  value = var.region
}

output "app_name" {
  value = var.app_name
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "alb_dns_name" {
  description = "DNS pubblico dell'ALB (punta qui il record DNS/app)"
  value       = aws_lb.main.dns_name
}

output "ecr_repository_url" {
  description = "URL del repository ECR per il push delle immagini"
  value       = aws_ecr_repository.main.repository_url
}

output "codebuild_project_name" {
  description = "Progetto CodeBuild per la build server-side dell'immagine"
  value       = aws_codebuild_project.main.name
}

output "codebuild_source_bucket" {
  description = "Bucket S3 dove deploy.sh carica il sorgente per CodeBuild"
  value       = aws_s3_bucket.codebuild_source.bucket
}

output "ecs_cluster_name" {
  value = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  value = aws_ecs_service.app.name
}

output "cognito_user_pool_id" {
  value = aws_cognito_user_pool.main.id
}

output "cognito_client_id" {
  value = aws_cognito_user_pool_client.main.id
}

output "rds_endpoint" {
  value = aws_db_instance.main.endpoint
}

output "database_url_secret_arn" {
  description = "ARN del segreto Secrets Manager con la connection string"
  value       = aws_secretsmanager_secret.database_url.arn
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.app.name
}
