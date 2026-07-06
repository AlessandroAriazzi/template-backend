# ================================================================
# VARIABILI — Modulo backend-infra (Azure)
# Compute: Container Apps. DB: PostgreSQL Flexible Server.
# Auth: Entra External ID. Registry: ACR. Segreti: Key Vault.
# ================================================================

variable "location" {
  description = "Regione Azure (es. westeurope)"
  type        = string
  default     = "westeurope"
}

variable "environment" {
  description = "Nome ambiente: dev o prod"
  type        = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment deve essere 'dev' o 'prod'."
  }
}

variable "app_name" {
  description = "Nome applicazione — usato per il naming di tutte le risorse"
  type        = string
}

# ── Entra External ID (auth) ─────────────────────────────────────
variable "entra_tenant_id" {
  description = "Tenant ID Entra External ID (CIAM) usato dal backend per validare i token. Il tenant deve pre-esistere"
  type        = string
}

variable "app_redirect_uris" {
  description = "Redirect URI SPA autorizzati per l'app registration"
  type        = list(string)
  default     = ["http://localhost:3000/callback"]
}

# ── PostgreSQL Flexible Server ───────────────────────────────────
variable "db_name" {
  description = "Nome del database applicativo"
  type        = string
  default     = "app"
}

variable "db_admin_username" {
  description = "Utente amministratore del server PostgreSQL"
  type        = string
  default     = "app_admin"
}

variable "db_version" {
  description = "Versione PostgreSQL (es. 16)"
  type        = string
  default     = "16"
}

variable "db_sku_name" {
  description = "SKU del Flexible Server (es. B_Standard_B1ms per dev, GP_Standard_D2ds_v5 per prod)"
  type        = string
  default     = "B_Standard_B1ms"
}

variable "db_storage_mb" {
  description = "Storage in MB (min 32768)"
  type        = number
  default     = 32768
}

variable "backup_retention_days" {
  description = "Giorni di retention dei backup"
  type        = number
  default     = 7
}

variable "enable_high_availability" {
  description = "Abilita HA zone-redundant sul Flexible Server. Consigliato per prod"
  type        = bool
  default     = false
}

# ── Container Apps ───────────────────────────────────────────────
variable "container_port" {
  description = "Porta esposta dal container (allineata a PORT nel Dockerfile)"
  type        = number
  default     = 8080
}

variable "container_image" {
  description = "Immagine iniziale (placeholder finché la CI non pubblica su ACR)"
  type        = string
  default     = "mcr.microsoft.com/k8se/quickstart:latest"
}

variable "cpu" {
  description = "vCPU per replica (es. 0.5)"
  type        = number
  default     = 0.5
}

variable "memory" {
  description = "Memoria per replica (es. 1Gi)"
  type        = string
  default     = "1Gi"
}

variable "min_replicas" {
  description = "Numero minimo di repliche (0 = scale-to-zero)"
  type        = number
  default     = 0
}

variable "max_replicas" {
  description = "Numero massimo di repliche"
  type        = number
  default     = 3
}

# ── ACR ──────────────────────────────────────────────────────────
variable "acr_sku" {
  description = "SKU Azure Container Registry (Basic/Standard/Premium)"
  type        = string
  default     = "Basic"
}
