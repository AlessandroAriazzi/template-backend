terraform {
  required_version = ">= 1.5"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.100"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 2.47"
    }
  }

  backend "azurerm" {
    key = "backend-infra/prod.tfstate"
  }
}

provider "azurerm" {
  features {}
}

provider "azuread" {
  tenant_id = var.entra_tenant_id
}

module "backend_infra" {
  source = "../../modules/backend-infra"

  location    = var.location
  environment = "prod"
  app_name    = var.app_name
  db_name     = var.db_name

  entra_tenant_id   = var.entra_tenant_id
  app_redirect_uris = var.app_redirect_uris

  # ── PostgreSQL ───────────────────────────────────────────────────────────
  db_sku_name              = var.db_sku_name
  db_storage_mb            = 65536
  backup_retention_days    = 14
  enable_high_availability = true

  # ── Container Apps ───────────────────────────────────────────────────────
  cpu          = 1.0
  memory       = "2Gi"
  min_replicas = 1 # niente scale-to-zero in prod
  max_replicas = 5

  # ── ACR ──────────────────────────────────────────────────────────────────
  acr_sku = "Standard"
}

output "acr_login_server" { value = module.backend_infra.acr_login_server }
output "acr_name" { value = module.backend_infra.acr_name }
output "container_app_name" { value = module.backend_infra.container_app_name }
output "container_app_fqdn" { value = module.backend_infra.container_app_fqdn }
output "entra_client_id" { value = module.backend_infra.entra_client_id }
output "resource_group_name" { value = module.backend_infra.resource_group_name }
output "postgres_fqdn" { value = module.backend_infra.postgres_fqdn }
output "key_vault_name" { value = module.backend_infra.key_vault_name }
output "location" { value = var.location }
output "app_name" { value = var.app_name }
