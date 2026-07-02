# ================================================================
# OUTPUT — Modulo backend-infra (Azure)
# ================================================================

output "location" {
  value = var.location
}

output "app_name" {
  value = var.app_name
}

output "resource_group_name" {
  value = azurerm_resource_group.main.name
}

output "acr_login_server" {
  description = "Login server ACR per il push delle immagini"
  value       = azurerm_container_registry.main.login_server
}

output "acr_name" {
  value = azurerm_container_registry.main.name
}

output "container_app_name" {
  value = azurerm_container_app.main.name
}

output "container_app_fqdn" {
  description = "FQDN pubblico del Container App"
  value       = azurerm_container_app.main.ingress[0].fqdn
}

output "entra_client_id" {
  description = "Client ID (audience) dell'app registration — env AZURE_CLIENT_ID"
  value       = azuread_application.backend.client_id
}

output "postgres_fqdn" {
  value = azurerm_postgresql_flexible_server.main.fqdn
}

output "key_vault_name" {
  value = azurerm_key_vault.main.name
}

output "database_url_secret_id" {
  value = azurerm_key_vault_secret.database_url.id
}
