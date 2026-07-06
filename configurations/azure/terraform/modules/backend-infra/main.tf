# ================================================================
# MODULO backend-infra (Azure)
# Container Apps · PostgreSQL Flexible Server · ACR · Key Vault ·
# Entra External ID (app registration) · Log Analytics
# ================================================================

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
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

locals {
  name = "${var.app_name}-${var.environment}"
  # ACR name: solo alfanumerico, minuscolo, 5-50 char.
  acr_name = lower(replace("acr${var.app_name}${var.environment}", "-", ""))
  tags = {
    application = var.app_name
    environment = var.environment
    managedBy   = "terraform"
  }
}

data "azurerm_client_config" "current" {}

# ── Resource Group ───────────────────────────────────────────────
resource "azurerm_resource_group" "main" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = local.tags
}

# ── Log Analytics (log Container Apps) ───────────────────────────
resource "azurerm_log_analytics_workspace" "main" {
  name                = "log-${local.name}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  sku                 = "PerGB2018"
  retention_in_days   = var.environment == "prod" ? 30 : 30
  tags                = local.tags
}

# ── Identità gestita (pull ACR + lettura Key Vault) ──────────────
resource "azurerm_user_assigned_identity" "app" {
  name                = "id-${local.name}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
}

# ── ACR ──────────────────────────────────────────────────────────
resource "azurerm_container_registry" "main" {
  name                = local.acr_name
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  sku                 = var.acr_sku
  admin_enabled       = false
  tags                = local.tags
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                = azurerm_container_registry.main.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
}

# ── PostgreSQL Flexible Server ───────────────────────────────────
resource "random_password" "db" {
  length  = 32
  special = false
}

resource "azurerm_postgresql_flexible_server" "main" {
  name                = "psql-${local.name}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  version             = var.db_version

  administrator_login    = var.db_admin_username
  administrator_password = random_password.db.result

  sku_name   = var.db_sku_name
  storage_mb = var.db_storage_mb

  backup_retention_days        = var.backup_retention_days
  geo_redundant_backup_enabled = var.environment == "prod"

  dynamic "high_availability" {
    for_each = var.enable_high_availability ? [1] : []
    content {
      mode = "ZoneRedundant"
    }
  }

  # Semplice: accesso pubblico + firewall per i servizi Azure. In prod valutare
  # l'integrazione VNet (delegated subnet) per accesso privato.
  public_network_access_enabled = true

  tags = local.tags

  lifecycle {
    ignore_changes = [zone]
  }
}

resource "azurerm_postgresql_flexible_server_database" "app" {
  name      = var.db_name
  server_id = azurerm_postgresql_flexible_server.main.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

# Consente ai servizi Azure (Container Apps) di raggiungere il DB.
resource "azurerm_postgresql_flexible_server_firewall_rule" "azure" {
  name             = "allow-azure-services"
  server_id        = azurerm_postgresql_flexible_server.main.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

# ── Key Vault: DATABASE_URL ──────────────────────────────────────
resource "azurerm_key_vault" "main" {
  name                       = substr("kv-${replace(local.name, "-", "")}", 0, 24)
  location                   = azurerm_resource_group.main.location
  resource_group_name        = azurerm_resource_group.main.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  purge_protection_enabled   = var.environment == "prod"
  soft_delete_retention_days = 7
  tags                       = local.tags
}

# Chi esegue terraform può scrivere i segreti.
resource "azurerm_role_assignment" "kv_admin" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# L'identità del container app può leggerli.
resource "azurerm_role_assignment" "kv_reader" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
}

resource "azurerm_key_vault_secret" "database_url" {
  name         = "database-url"
  key_vault_id = azurerm_key_vault.main.id
  value = format(
    "postgresql+asyncpg://%s:%s@%s:5432/%s?ssl=require",
    var.db_admin_username,
    random_password.db.result,
    azurerm_postgresql_flexible_server.main.fqdn,
    var.db_name,
  )
  depends_on = [azurerm_role_assignment.kv_admin]
}

# ── Entra External ID: app registration (auth) ───────────────────
resource "azuread_application" "backend" {
  display_name    = "app-${local.name}"
  identifier_uris = ["api://${local.name}"]

  single_page_application {
    redirect_uris = var.app_redirect_uris
  }

  api {
    requested_access_token_version = 2
  }
}

resource "azuread_service_principal" "backend" {
  client_id = azuread_application.backend.client_id
}

# ── Container Apps Environment + App ──────────────────────────────
resource "azurerm_container_app_environment" "main" {
  name                       = "cae-${local.name}"
  location                   = azurerm_resource_group.main.location
  resource_group_name        = azurerm_resource_group.main.name
  log_analytics_workspace_id = azurerm_log_analytics_workspace.main.id
  tags                       = local.tags
}

resource "azurerm_container_app" "main" {
  name                         = "ca-${local.name}"
  container_app_environment_id = azurerm_container_app_environment.main.id
  resource_group_name          = azurerm_resource_group.main.name
  revision_mode                = "Single"
  tags                         = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app.id]
  }

  registry {
    server   = azurerm_container_registry.main.login_server
    identity = azurerm_user_assigned_identity.app.id
  }

  secret {
    name                = "database-url"
    key_vault_secret_id = azurerm_key_vault_secret.database_url.id
    identity            = azurerm_user_assigned_identity.app.id
  }

  ingress {
    external_enabled = true
    target_port      = var.container_port
    transport        = "auto"
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = var.max_replicas

    container {
      name   = "app"
      image  = var.container_image
      cpu    = var.cpu
      memory = var.memory

      env {
        name  = "CLOUD_PROVIDER"
        value = "azure"
      }
      env {
        name  = "ENVIRONMENT"
        value = var.environment == "prod" ? "production" : "development"
      }
      env {
        name  = "AZURE_TENANT_ID"
        value = var.entra_tenant_id
      }
      env {
        name  = "AZURE_CLIENT_ID"
        value = azuread_application.backend.client_id
      }
      env {
        name  = "PORT"
        value = tostring(var.container_port)
      }
      env {
        name        = "DATABASE_URL"
        secret_name = "database-url"
      }
    }
  }

  # La CI aggiorna l'immagine: ignora il drift esterno.
  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }
}
