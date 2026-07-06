terraform {
  required_version = ">= 1.5"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }

  # ── Backend remoto (GCS) ─────────────────────────────────────────────────
  # OBBLIGATORIO in produzione: state locale = rischio perdita infrastruttura.
  # GCS fa locking nativo dello state. Usare un bucket separato da quello
  # Cloud Build (dati distinti, ACL distinte). Il `prefix` è fisso; il `bucket`
  # (che varia per progetto) si passa al init via backend.hcl.
  #
  # Setup (una tantum) — vedi bootstrap_state.sh:
  #   bash bootstrap_state.sh your-project-id europe-west1
  #
  # Init con il bucket del tuo progetto:
  #   cp backend.hcl.example backend.hcl   # poi modifica il bucket
  #   terraform init -backend-config=backend.hcl
  backend "gcs" {
    prefix = "backend-infra/prod"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

module "backend_infra" {
  source = "../../modules/backend-infra"

  # ── Identità progetto ────────────────────────────────────────────────────
  project_id  = var.project_id
  region      = var.region
  environment = "prod"
  app_name    = var.app_name
  db_name     = var.db_name

  # ── Cloud SQL ────────────────────────────────────────────────────────────
  db_tier                    = var.db_tier
  enable_public_ip           = var.enable_public_ip  # false di default
  enable_ha                  = true   # REGIONAL con failover automatico
  enable_backup              = true   # backup giornalieri + PITR
  enable_deletion_protection = true   # protezione eliminazione accidentale
  enable_ssl                 = true   # ENCRYPTED_ONLY
  office_ip                  = var.office_ip

  # ── VPC ──────────────────────────────────────────────────────────────────
  enable_vpc   = true               # IP privato nella VPC dedicata
  subnet_range = var.subnet_range   # /26 per ~50 istanze Cloud Run concorrenti

  # ── IAM ──────────────────────────────────────────────────────────────────
  enable_iam_authentication = true  # utente app autentica via token IAM — nessuna password
  enable_cicd_sa            = true  # crea SA cicd-<app>-prod per Bitbucket Pipelines

  # ── Logging ──────────────────────────────────────────────────────────────
  log_min_duration_statement = 500  # più sensibile rispetto a dev (1000ms)
  enable_connection_logging  = true

  # ── GCS Cloud Build ──────────────────────────────────────────────────────
  cloudbuild_bucket_location = "EU"  # bucket dual-region EU per prod

  # ── GCS Allegati (opzionale) ─────────────────────────────────────────────
  attachments_bucket_name  = var.attachments_bucket_name
  attachments_cors_origins = var.attachments_cors_origins
}

# ── Output diretti all'ambiente ──────────────────────────────────────────
output "instance_name"            { value = module.backend_infra.instance_name }
output "instance_connection_name" { value = module.backend_infra.instance_connection_name }
output "service_account_email"    { value = module.backend_infra.service_account_email }
output "artifact_registry_url"    { value = module.backend_infra.artifact_registry_url }
output "vpc_name"                 { value = module.backend_infra.vpc_name }
output "subnet_name"              { value = module.backend_infra.subnet_name }
output "db_user_iam"              { value = module.backend_infra.db_user_iam }
output "region"                   { value = var.region }
output "project_id"               { value = var.project_id }
output "app_name"                 { value = module.backend_infra.app_name }
output "db_name"                  { value = module.backend_infra.db_name }
output "cicd_sa_email"            { value = module.backend_infra.cicd_sa_email }
