terraform {
  required_version = ">= 1.5"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }

  # ── Backend remoto (GCS) ─────────────────────────────────────────────────
  # State condiviso e con lock: due `terraform apply` paralleli non corrompono
  # più lo state (GCS fa locking nativo). Il `prefix` è fisso per ambiente; il
  # `bucket` (che varia per progetto) si passa al init via backend.hcl.
  #
  # Setup (una tantum) — vedi bootstrap_state.sh:
  #   bash bootstrap_state.sh your-project-id europe-west1
  #
  # Init con il bucket del tuo progetto:
  #   cp backend.hcl.example backend.hcl   # poi modifica il bucket
  #   terraform init -backend-config=backend.hcl
  backend "gcs" {
    prefix = "backend-infra/dev"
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
  environment = "dev"
  app_name    = var.app_name
  db_name     = var.db_name

  # ── Cloud SQL ────────────────────────────────────────────────────────────
  db_tier                    = var.db_tier
  enable_public_ip           = true   # IP pubblico per accesso dev
  enable_ha                  = false  # no HA in dev
  enable_backup              = false  # no backup in dev
  enable_deletion_protection = false  # facilita cleanup
  enable_ssl                 = false
  office_ip                  = var.office_ip

  # ── VPC ──────────────────────────────────────────────────────────────────
  enable_vpc = false  # dev usa IP pubblico, nessuna VPC

  # ── IAM ──────────────────────────────────────────────────────────────────
  enable_iam_authentication = false  # dev usa utente app con password

  # ── Logging ──────────────────────────────────────────────────────────────
  log_min_duration_statement = 1000
  enable_connection_logging  = false

  # ── GCS Cloud Build ──────────────────────────────────────────────────────
  cloudbuild_bucket_location      = var.region  # bucket regionale per dev
  cloudbuild_bucket_force_destroy = true        # cleanup facile in dev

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