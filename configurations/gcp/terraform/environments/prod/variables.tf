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
  description = "Tier macchina Cloud SQL — scalare in base al carico reale"
  type        = string
  default     = "db-g1-small"
}

variable "subnet_range" {
  description = "CIDR subnet per Direct VPC Egress. /26 = ~50 istanze Cloud Run concorrenti"
  type        = string
  default     = "10.0.0.0/26"
}

variable "enable_public_ip" {
  description = "Abilita IP pubblico con whitelist. False di default: usa Cloud SQL Auth Proxy"
  type        = bool
  default     = false
}

variable "office_ip" {
  description = "IP pubblico ufficio per whitelist Cloud SQL. Obbligatorio se enable_public_ip=true"
  type        = string
  default     = ""
}

variable "attachments_bucket_name" {
  description = "Nome bucket GCS per allegati. Vuoto = non creato. Nome globalmente unico (es. 'your-project-id-attachments-prod')"
  type        = string
  default     = ""
}

variable "attachments_cors_origins" {
  description = "Origini CORS autorizzate per il bucket allegati. Vuoto = CORS non configurato"
  type        = list(string)
  default     = []
}
