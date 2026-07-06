terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # ── Backend remoto (S3 + DynamoDB lock) ──────────────────────────────────
  # Bucket e tabella si creano una tantum con scripts/bootstrap_state.sh.
  # Il bucket/tabella variano per account: passali al init via backend.hcl.
  #   cp backend.hcl.example backend.hcl   # poi modifica i valori
  #   terraform init -backend-config=backend.hcl
  backend "s3" {
    key = "backend-infra/dev/terraform.tfstate"
  }
}

provider "aws" {
  region = var.region
}

module "backend_infra" {
  source = "../../modules/backend-infra"

  region      = var.region
  environment = "dev"
  app_name    = var.app_name
  db_name     = var.db_name

  # ── Rete ─────────────────────────────────────────────────────────────────
  enable_nat_gateway = false # dev: task in subnet pubblica, no costo NAT

  # ── RDS ──────────────────────────────────────────────────────────────────
  db_instance_class          = "db.t4g.micro"
  enable_multi_az            = false
  backup_retention_days      = 1
  enable_deletion_protection = false

  # ── ECS ──────────────────────────────────────────────────────────────────
  task_cpu      = 256
  task_memory   = 512
  desired_count = 1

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
