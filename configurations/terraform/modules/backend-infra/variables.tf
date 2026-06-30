# ================================================================
# VARIABILI — Modulo backend-infra
# ================================================================

# ── Progetto & Regione ───────────────────────────────────────────
variable "project_id" {
  description = "ID del progetto GCP"
  type        = string
}

variable "region" {
  description = "Regione GCP (es. europe-west1)"
  type        = string
  default     = "europe-west1"
}

variable "environment" {
  description = "Nome ambiente: dev o prod"
  type        = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment deve essere 'dev' o 'prod'."
  }
}

# ── Naming ───────────────────────────────────────────────────────
variable "app_name" {
  description = "Nome applicazione — usato per il naming di tutte le risorse (es. 'your-app')"
  type        = string
}

variable "db_name" {
  description = "Nome del database PostgreSQL applicativo (es. 'your_database')"
  type        = string
}

# ── Cloud SQL ────────────────────────────────────────────────────
variable "db_version" {
  description = "Versione PostgreSQL (es. POSTGRES_17)"
  type        = string
  default     = "POSTGRES_17"
}

variable "db_tier" {
  description = "Tier macchina Cloud SQL (es. db-g1-small, db-n1-standard-1)"
  type        = string
  default     = "db-g1-small"
}

variable "enable_ha" {
  description = "Abilita High Availability REGIONAL con failover automatico. Consigliato solo per prod"
  type        = bool
  default     = false
}

variable "enable_backup" {
  description = "Abilita backup giornalieri con retention 7 giorni e Point-in-Time Recovery"
  type        = bool
  default     = false
}

variable "enable_deletion_protection" {
  description = "Abilita deletion protection sull'istanza Cloud SQL"
  type        = bool
  default     = false
}

variable "enable_public_ip" {
  description = "Assegna IP pubblico all'istanza (true per dev, false per prod con VPC privata)"
  type        = bool
  default     = true
}

variable "enable_ssl" {
  description = "Forza SSL obbligatorio (ENCRYPTED_ONLY). Consigliato per prod"
  type        = bool
  default     = false
}

variable "office_ip" {
  description = "IP pubblico ufficio per whitelist Cloud SQL. Vuoto = nessuna rete autorizzata impostata"
  type        = string
  default     = ""
}

# ── VPC / Rete ───────────────────────────────────────────────────
variable "enable_vpc" {
  description = "Crea VPC dedicata con IP privato e Private Service Connection. Necessario per prod"
  type        = bool
  default     = false
}

variable "subnet_range" {
  description = "CIDR della subnet per Direct VPC Egress (es. 10.0.0.0/26). Obbligatorio se enable_vpc=true. Scegliere un range non in conflitto con altre VPC del progetto"
  type        = string
  default     = ""

  validation {
    condition     = var.subnet_range == "" || can(cidrhost(var.subnet_range, 0))
    error_message = "subnet_range deve essere un CIDR valido (es. 10.0.0.0/26) oppure stringa vuota."
  }
}

# ── IAM DB Auth ──────────────────────────────────────────────────
variable "enable_iam_authentication" {
  description = "Abilita IAM DB Authentication. Necessario per prod: l'utente app si autentica via token IAM"
  type        = bool
  default     = false
}

# ── Logging ──────────────────────────────────────────────────────
variable "log_min_duration_statement" {
  description = "Logga le query più lente di N millisecondi (1000 per dev, 500 per prod)"
  type        = number
  default     = 1000
}

variable "enable_connection_logging" {
  description = "Abilita log di connessioni, disconnessioni e lock wait. Consigliato per prod"
  type        = bool
  default     = false
}

# ── GCS Bucket Cloud Build ───────────────────────────────────────
variable "cloudbuild_bucket_location" {
  description = "Location del bucket Cloud Build: regione singola (dev) o 'EU' multi-region (prod). Se vuoto usa var.region"
  type        = string
  default     = ""
}

variable "cloudbuild_bucket_force_destroy" {
  description = "Permette a terraform destroy di cancellare il bucket anche se non è vuoto. Usare true solo in dev"
  type        = bool
  default     = false
}

# ── CI/CD Service Account ────────────────────────────────────────
variable "enable_cicd_sa" {
  description = "Crea il Service Account CI/CD (cicd-<app_name>-<env>) con i permessi minimi per Bitbucket Pipelines: Cloud Build, Artifact Registry, Cloud Run, Secret Manager"
  type        = bool
  default     = false
}

# ── GCS Bucket Allegati ──────────────────────────────────────────
variable "attachments_bucket_name" {
  description = "Nome del bucket GCS per allegati applicativi. Vuoto = bucket non creato. Il nome deve essere globalmente unico (es. 'your-project-id-attachments-dev')"
  type        = string
  default     = ""
}

variable "attachments_cors_origins" {
  description = "Origini CORS autorizzate per il bucket allegati. Vuoto = CORS non configurato. Dev: ['http://localhost:3000']. Prod: ['https://your-app.web.app']"
  type        = list(string)
  default     = []
}
