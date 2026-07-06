# ================================================================
# OUTPUT — Modulo backend-infra
# Usati da scripts/init_secrets.sh per leggere valori post-apply
# ================================================================

output "instance_name" {
  description = "Nome istanza Cloud SQL"
  value       = google_sql_database_instance.main.name
}

output "instance_connection_name" {
  description = "Connection name Cloud SQL nel formato PROJECT:REGION:INSTANCE"
  value       = google_sql_database_instance.main.connection_name
}

output "service_account_email" {
  description = "Email del Service Account Cloud Run"
  value       = google_service_account.cloudrun_sa.email
}

output "artifact_registry_url" {
  description = "URL base Artifact Registry (senza tag)"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${local.ar_repo_name}"
}

output "app_name" {
  description = "Nome applicazione — usato per costruire service name e image name negli script deploy"
  value       = var.app_name
}

output "vpc_name" {
  description = "Nome VPC (valorizzato solo se enable_vpc = true)"
  value       = var.enable_vpc ? google_compute_network.vpc[0].name : null
}

output "subnet_name" {
  description = "Nome subnet (valorizzato solo se enable_vpc = true)"
  value       = var.enable_vpc ? google_compute_subnetwork.subnet[0].name : null
}

output "db_user_iam" {
  description = "Nome utente PostgreSQL IAM per l'utente app prod (formato: sa-name@project.iam)"
  value       = var.enable_iam_authentication ? trimsuffix(google_service_account.cloudrun_sa.email, ".gserviceaccount.com") : null
}

output "attachments_bucket_name" {
  description = "Nome bucket GCS allegati (null se non abilitato)"
  value       = var.attachments_bucket_name != "" ? var.attachments_bucket_name : null
}

output "db_name" {
  description = "Nome del database applicativo"
  value       = var.db_name
}

output "cicd_sa_email" {
  description = "Email del Service Account CI/CD Bitbucket (null se enable_cicd_sa = false)"
  value       = var.enable_cicd_sa ? google_service_account.cicd_sa[0].email : null
}
