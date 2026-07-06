variable "location" {
  description = "Regione Azure"
  type        = string
  default     = "westeurope"
}

variable "app_name" {
  description = "Nome applicazione — naming di tutte le risorse"
  type        = string
}

variable "db_name" {
  description = "Nome database PostgreSQL applicativo"
  type        = string
  default     = "app"
}

variable "entra_tenant_id" {
  description = "Tenant ID Entra External ID (CIAM)"
  type        = string
}

variable "app_redirect_uris" {
  description = "Redirect URI SPA per l'app registration"
  type        = list(string)
  default     = ["http://localhost:3000/callback"]
}
