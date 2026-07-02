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

  # ── Backend remoto (Azure Storage) ───────────────────────────────────────
  # Storage account + container si creano una tantum con scripts/bootstrap_state.sh.
  # I valori (variano per subscription) si passano al init via backend.hcl:
  #   cp backend.hcl.example backend.hcl   # poi modifica i valori
  #   terraform init -backend-config=backend.hcl
  backend "azurerm" {
    key = "backend-infra/dev.tfstate"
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
  environment = "dev"
  app_name    = var.app_name
  db_name     = var.db_name

  entra_tenant_id   = var.entra_tenant_id
  app_redirect_uris = var.app_redirect_uris

  # ── PostgreSQL ───────────────────────────────────────────────────────────
  db_sku_name              = "B_Standard_B1ms"
  db_storage_mb            = 32768
  enable_high_availability = false

  # ── Container Apps ───────────────────────────────────────────────────────
  cpu          = 0.5
  memory       = "1Gi"
  min_replicas = 0 # scale-to-zero in dev
  max_replicas = 2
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
