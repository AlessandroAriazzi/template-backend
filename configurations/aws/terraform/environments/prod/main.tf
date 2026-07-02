terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    key = "backend-infra/prod/terraform.tfstate"
  }
}

provider "aws" {
  region = var.region
}

module "backend_infra" {
  source = "../../modules/backend-infra"

  region      = var.region
  environment = "prod"
  app_name    = var.app_name
  db_name     = var.db_name

  # ── Rete ─────────────────────────────────────────────────────────────────
  enable_nat_gateway = true # prod: task in subnet private con egress via NAT

  # ── RDS ──────────────────────────────────────────────────────────────────
  db_instance_class          = var.db_instance_class
  db_allocated_storage       = 50
  enable_multi_az            = true
  backup_retention_days      = 7
  enable_deletion_protection = true

  # ── ECS ──────────────────────────────────────────────────────────────────
  task_cpu      = 512
  task_memory   = 1024
  desired_count = 2

  # ── HTTPS ────────────────────────────────────────────────────────────────
  certificate_arn = var.certificate_arn

  # ── Cognito ──────────────────────────────────────────────────────────────
  cognito_callback_urls = var.cognito_callback_urls
  cognito_logout_urls   = var.cognito_logout_urls
}

output "alb_dns_name" { value = module.backend_infra.alb_dns_name }
output "ecr_repository_url" { value = module.backend_infra.ecr_repository_url }
output "codebuild_project_name" { value = module.backend_infra.codebuild_project_name }
output "codebuild_source_bucket" { value = module.backend_infra.codebuild_source_bucket }
output "ecs_cluster_name" { value = module.backend_infra.ecs_cluster_name }
output "ecs_service_name" { value = module.backend_infra.ecs_service_name }
output "cognito_user_pool_id" { value = module.backend_infra.cognito_user_pool_id }
output "cognito_client_id" { value = module.backend_infra.cognito_client_id }
output "rds_endpoint" { value = module.backend_infra.rds_endpoint }
output "database_url_secret_arn" { value = module.backend_infra.database_url_secret_arn }
output "region" { value = var.region }
output "app_name" { value = var.app_name }
