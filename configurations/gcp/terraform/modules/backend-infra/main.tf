terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

# ================================================================
# LOCALS — Naming convention e valori derivati
# ================================================================
locals {
  instance_name    = "sqldb-${var.app_name}-${var.environment}"
  sa_name          = "sa-${substr(var.app_name, 0, 10)}-cr-${var.environment}"
  ar_repo_name     = "backend-${var.app_name}-${var.environment}"
  vpc_name         = "vpc-${var.app_name}-${var.environment}"
  subnet_name      = "subnet-${var.app_name}-${var.environment}"
  private_ip_range = "google-managed-services-vpc-${var.app_name}-${var.environment}"
  bucket_location  = var.cloudbuild_bucket_location != "" ? var.cloudbuild_bucket_location : var.region

  # Flag DB Cloud SQL
  db_flags = merge(
    {
      log_min_duration_statement = tostring(var.log_min_duration_statement)
    },
    var.enable_connection_logging ? {
      log_connections    = "on"
      log_disconnections = "on"
      log_lock_waits     = "on"
    } : {},
    var.enable_iam_authentication ? {
      "cloudsql.iam_authentication" = "on"
    } : {}
  )

  # Secret names — comuni a dev e prod
  secret_names_common = [
    "${var.environment}-project-id",
    "${var.environment}-instance-connection",
    "${var.environment}-db-name",
    "${var.environment}-db-user-postgres",
    "${var.environment}-db-password-postgres",
    "${var.environment}-db-user-owner",
    "${var.environment}-db-password-owner",
    "${var.environment}-cloudrun-sa-email",
  ]

  # dev: aggiunge utente app con password
  secret_names_dev = ["${var.environment}-db-user-app", "${var.environment}-db-password-app"]

  # prod: aggiunge utente IAM (nessuna password)
  secret_names_prod = ["${var.environment}-db-user-iam"]

  secret_names = concat(
    local.secret_names_common,
    var.enable_iam_authentication ? local.secret_names_prod : local.secret_names_dev
  )
}

# ================================================================
# API GCP
# ================================================================
resource "google_project_service" "services" {
  for_each = toset(concat(
    [
      "sqladmin.googleapis.com",
      "secretmanager.googleapis.com",
      "iam.googleapis.com",
      "run.googleapis.com",
      "cloudbuild.googleapis.com",
      "artifactregistry.googleapis.com",
    ],
    var.enable_vpc ? [
      "servicenetworking.googleapis.com",
      "compute.googleapis.com",
    ] : []
  ))

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# ================================================================
# VPC — solo prod (enable_vpc = true)
# ================================================================
resource "google_compute_network" "vpc" {
  count                   = var.enable_vpc ? 1 : 0
  project                 = var.project_id
  name                    = local.vpc_name
  auto_create_subnetworks = false
  depends_on              = [google_project_service.services]
}

resource "google_compute_subnetwork" "subnet" {
  count         = var.enable_vpc ? 1 : 0
  project       = var.project_id
  name          = local.subnet_name
  network       = google_compute_network.vpc[0].id
  region        = var.region
  ip_cidr_range = var.subnet_range
}

# Range IP riservato per Private Service Connection (VPC peering con Google services)
resource "google_compute_global_address" "private_ip_range" {
  count         = var.enable_vpc ? 1 : 0
  project       = var.project_id
  name          = local.private_ip_range
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.vpc[0].id
}

# Peering tra la VPC e i servizi Google (necessario per Cloud SQL con IP privato)
resource "google_service_networking_connection" "private_vpc_connection" {
  count                   = var.enable_vpc ? 1 : 0
  network                 = google_compute_network.vpc[0].id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_ip_range[0].name]
  depends_on              = [google_project_service.services]
}

# ================================================================
# CLOUD SQL
# ================================================================
resource "google_sql_database_instance" "main" {
  project             = var.project_id
  name                = local.instance_name
  database_version    = var.db_version
  region              = var.region
  deletion_protection = var.enable_deletion_protection

  settings {
    tier              = var.db_tier
    edition           = "ENTERPRISE"
    availability_type = var.enable_ha ? "REGIONAL" : "ZONAL"
    disk_type         = "PD_SSD"
    disk_size         = 10
    disk_autoresize   = true

    # Limite auto-increase: più ampio in prod per gestire carichi maggiori
    disk_autoresize_limit = var.enable_ha ? 100 : 50
    deletion_protection_enabled = var.enable_deletion_protection

    ip_configuration {
      ipv4_enabled = var.enable_public_ip
      ssl_mode     = var.enable_ssl ? "ENCRYPTED_ONLY" : "ALLOW_UNENCRYPTED_AND_ENCRYPTED"

      # IP privato nella VPC — solo prod
      private_network = var.enable_vpc ? google_compute_network.vpc[0].id : null

      # Whitelist IP ufficio per accesso diretto — opzionale
      dynamic "authorized_networks" {
        for_each = var.office_ip != "" ? [var.office_ip] : []
        content {
          name  = "office"
          value = "${authorized_networks.value}/32"
        }
      }
    }

    backup_configuration {
      enabled                        = var.enable_backup
      start_time                     = "02:00"
      point_in_time_recovery_enabled = var.enable_backup

      dynamic "backup_retention_settings" {
        for_each = var.enable_backup ? [1] : []
        content {
          retained_backups = 7
        }
      }
    }

    dynamic "database_flags" {
      for_each = local.db_flags
      content {
        name  = database_flags.key
        value = database_flags.value
      }
    }
  }

  lifecycle {
    prevent_destroy = true
    # In prod, IP pubblico senza whitelist = DB esposto a internet
    precondition {
      condition     = !(var.environment == "prod" && var.enable_public_ip && var.office_ip == "")
      error_message = "In prod, office_ip è obbligatorio quando enable_public_ip = true."
    }
  }

  depends_on = [
    google_project_service.services,
    # Attende il VPC peering prima di creare l'istanza con IP privato
    google_service_networking_connection.private_vpc_connection,
  ]
}

# Database applicativo
resource "google_sql_database" "app_db" {
  project  = var.project_id
  instance = google_sql_database_instance.main.name
  name     = var.db_name
}

# ── Utente IAM (solo prod) ────────────────────────────────────────────────
# L'utente app di produzione si autentica tramite IAM — nessuna password.
# Per dev, gli utenti con password (db_owner + db_app) sono creati da init_secrets.sh.
resource "google_sql_user" "iam_app_user" {
  count    = var.enable_iam_authentication ? 1 : 0
  project  = var.project_id
  instance = google_sql_database_instance.main.name
  name     = trimsuffix(google_service_account.cloudrun_sa.email, ".gserviceaccount.com")
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"
}

# ================================================================
# SERVICE ACCOUNT
# ================================================================
resource "google_service_account" "cloudrun_sa" {
  project      = var.project_id
  account_id   = local.sa_name
  display_name = "Cloud Run ${upper(var.environment)} — ${var.db_name}"
  description  = "Service account per il backend su Cloud Run in ambiente ${var.environment}"
}

# Connessione a Cloud SQL tramite Python Cloud SQL Connector
resource "google_project_iam_member" "cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Lettura segreti da Secret Manager a runtime — accesso a tutti i secret del progetto.
resource "google_project_iam_member" "secret_accessor" {
  project = var.project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# IAM DB Auth — necessario per autenticarsi come utente PostgreSQL IAM (solo prod)
resource "google_project_iam_member" "cloudsql_instance_user" {
  count   = var.enable_iam_authentication ? 1 : 0
  project = var.project_id
  role    = "roles/cloudsql.instanceUser"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Firma URL per accesso temporaneo ad allegati GCS (self-impersonation — scope minimo)
resource "google_service_account_iam_member" "token_creator" {
  service_account_id = google_service_account.cloudrun_sa.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Invocazione di Cloud Functions da Cloud Run
resource "google_project_iam_member" "cloudfunctions_invoker" {
  project = var.project_id
  role    = "roles/cloudfunctions.invoker"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Ricezione eventi Eventarc (es. trigger da GCS, Pub/Sub, ecc.)
resource "google_project_iam_member" "eventarc_receiver" {
  project = var.project_id
  role    = "roles/eventarc.eventReceiver"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Accesso admin a Firebase (Firestore, Auth, ecc.)
resource "google_project_iam_member" "firebase_admin" {
  project = var.project_id
  role    = "roles/firebase.admin"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Scrittura log su Cloud Logging
resource "google_project_iam_member" "logs_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Scrittura metriche custom su Cloud Monitoring
resource "google_project_iam_member" "monitoring_metric_writer" {
  project = var.project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# Nota: roles/compute.networkUser per il Cloud Run Service Agent (Direct VPC Egress)
# non è gestito qui perché richiede rilevamento dinamico del Service Agent email.
# Viene assegnato da scripts/init_secrets.sh (stessa logica del setup_prod.sh originale).

# ================================================================
# ARTIFACT REGISTRY
# ================================================================
resource "google_artifact_registry_repository" "docker_repo" {
  project       = var.project_id
  location      = var.region
  repository_id = local.ar_repo_name
  format        = "DOCKER"
  description   = "Docker images — ${var.app_name}"
  depends_on    = [google_project_service.services]
}

# ================================================================
# GCS BUCKET — staging artefatti Cloud Build
# ================================================================
resource "google_storage_bucket" "cloudbuild" {
  project                     = var.project_id
  name                        = "${var.project_id}-cloudbuild-${var.environment}"
  location                    = local.bucket_location
  force_destroy               = var.cloudbuild_bucket_force_destroy
  uniform_bucket_level_access = true
}

# ================================================================
# GCS BUCKET — allegati applicativi (opzionale)
# Creato solo se attachments_bucket_name != ""
# ================================================================
resource "google_storage_bucket" "attachments" {
  count                       = var.attachments_bucket_name != "" ? 1 : 0
  project                     = var.project_id
  name                        = var.attachments_bucket_name
  location                    = var.region
  force_destroy               = false
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  versioning {
    enabled = true
  }

  dynamic "cors" {
    for_each = length(var.attachments_cors_origins) > 0 ? [1] : []
    content {
      origin          = var.attachments_cors_origins
      method          = ["GET", "PUT", "POST", "DELETE", "HEAD", "OPTIONS"]
      response_header = ["Content-Type", "Authorization", "x-goog-resumable"]
      max_age_seconds = 3600
    }
  }
}

# Il SA Cloud Run può leggere e scrivere oggetti nel bucket allegati
resource "google_storage_bucket_iam_member" "attachments_object_admin" {
  count  = var.attachments_bucket_name != "" ? 1 : 0
  bucket = google_storage_bucket.attachments[0].name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# ================================================================
# SECRET MANAGER — struttura secret (senza valori)
# I valori vengono inseriti da scripts/init_secrets.sh
# ================================================================
resource "google_secret_manager_secret" "secrets" {
  for_each  = toset(local.secret_names)
  project   = var.project_id
  secret_id = each.value

  replication {
    auto {}
  }

  depends_on = [google_project_service.services]
}

# ================================================================
# SERVICE ACCOUNT CI/CD — Bitbucket Pipelines (enable_cicd_sa = true)
# ================================================================
# SA con permessi minimi per la pipeline: build immagini, push su AR,
# deploy Cloud Run, esecuzione migration job, lettura secret applicativi.
# La JSON key viene generata manualmente una volta e salvata come
# variabile secured GCLOUD_SA_KEY su Bitbucket (base64-encoded).
resource "google_service_account" "cicd_sa" {
  count        = var.enable_cicd_sa ? 1 : 0
  project      = var.project_id
  account_id   = "cicd-${substr(var.app_name, 0, 12)}-${var.environment}"
  display_name = "CI/CD Bitbucket — ${var.app_name} ${upper(var.environment)}"
  description  = "Service account per Bitbucket Pipelines. Permessi minimi per build, push e deploy."
}

# Lanciare build su Cloud Build
resource "google_project_iam_member" "cicd_cloudbuild_editor" {
  count   = var.enable_cicd_sa ? 1 : 0
  project = var.project_id
  role    = "roles/cloudbuild.builds.editor"
  member  = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}

# Push immagini + gestione tag su Artifact Registry
# repoAdmin richiesto: writer non include tags.delete (necessario per sovrascrivere :latest)
resource "google_artifact_registry_repository_iam_member" "cicd_ar_admin" {
  count      = var.enable_cicd_sa ? 1 : 0
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.docker_repo.repository_id
  role       = "roles/artifactregistry.repoAdmin"
  member     = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}

# Deploy Cloud Run services e jobs
resource "google_project_iam_member" "cicd_run_admin" {
  count   = var.enable_cicd_sa ? 1 : 0
  project = var.project_id
  role    = "roles/run.admin"
  member  = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}

# Impersonare il SA Cloud Run durante gcloud run deploy
resource "google_service_account_iam_member" "cicd_impersonate_cloudrun_sa" {
  count              = var.enable_cicd_sa ? 1 : 0
  service_account_id = google_service_account.cloudrun_sa.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}

# Impersonare il Cloud Build Service Agent durante gcloud builds submit
# Il Service Agent non accetta binding a livello SA — binding a livello progetto obbligatorio
resource "google_project_iam_member" "cicd_impersonate_cloudbuild_agent" {
  count   = var.enable_cicd_sa ? 1 : 0
  project = var.project_id
  role    = "roles/iam.serviceAccountUser"
  member  = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}

# Lettura/scrittura bucket Cloud Build (staging sorgenti + log)
resource "google_storage_bucket_iam_member" "cicd_cloudbuild_bucket" {
  count  = var.enable_cicd_sa ? 1 : 0
  bucket = google_storage_bucket.cloudbuild.name
  role   = "roles/storage.admin"
  member = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}

# Lettura secret applicativi (necessaria al migration job per connettersi al DB)
resource "google_project_iam_member" "cicd_secret_accessor" {
  count   = var.enable_cicd_sa ? 1 : 0
  project = var.project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}

# Deploy su Firebase Hosting dalla pipeline CI/CD
resource "google_project_iam_member" "cicd_firebase_hosting_admin" {
  count   = var.enable_cicd_sa ? 1 : 0
  project = var.project_id
  role    = "roles/firebasehosting.admin"
  member  = "serviceAccount:${google_service_account.cicd_sa[0].email}"
}
