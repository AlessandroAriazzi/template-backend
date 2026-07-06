variable "project_id" {
  description = "ID del progetto GCP"
  type        = string
}

variable "region" {
  description = "Regione GCP (es. europe-west1)"
  type        = string
  default     = "europe-west1"
}

variable "app_name" {
  description = "Nome applicazione — usato per il naming di tutte le risorse"
  type        = string
}

variable "db_name" {
  description = "Nome database PostgreSQL applicativo (es. your_database)"
  type        = string
}

variable "db_tier" {
  description = "Tier macchina Cloud SQL"
  type        = string
  default     = "db-g1-small"
}

variable "office_ip" {
  description = "IP pubblico ufficio per whitelist Cloud SQL. Vuoto = nessuna whitelist"
  type        = string
  default     = ""
}

variable "attachments_bucket_name" {
  description = "Nome bucket GCS per allegati. Vuoto = non creato. Nome globalmente unico (es. 'your-project-id-attachments-dev')"
  type        = string
  default     = ""
}

variable "attachments_cors_origins" {
  description = "Origini CORS autorizzate per il bucket allegati. Vuoto = CORS non configurato"
  type        = list(string)
  default     = []
}
