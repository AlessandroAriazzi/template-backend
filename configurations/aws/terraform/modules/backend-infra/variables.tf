# ================================================================
# VARIABILI — Modulo backend-infra (AWS)
# Compute: ECS Fargate + ALB. DB: RDS PostgreSQL. Auth: Cognito.
# ================================================================

# ── Identità & Regione ───────────────────────────────────────────
variable "region" {
  description = "Regione AWS (es. eu-west-1)"
  type        = string
  default     = "eu-west-1"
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

# ── Rete ─────────────────────────────────────────────────────────
variable "vpc_cidr" {
  description = "CIDR della VPC (es. 10.0.0.0/16)"
  type        = string
  default     = "10.0.0.0/16"
}

variable "az_count" {
  description = "Numero di Availability Zone (min 2 per ALB e RDS Multi-AZ)"
  type        = number
  default     = 2
}

variable "enable_nat_gateway" {
  description = "Crea NAT Gateway per l'egress delle subnet private (necessario se i task Fargate girano in subnet private). Costo orario: preferire true in prod"
  type        = bool
  default     = false
}

# ── RDS PostgreSQL ───────────────────────────────────────────────
variable "db_name" {
  description = "Nome del database applicativo (es. app)"
  type        = string
}

variable "db_username" {
  description = "Utente master del database"
  type        = string
  default     = "app_admin"
}

variable "db_engine_version" {
  description = "Versione PostgreSQL (es. 17.2)"
  type        = string
  default     = "17.2"
}

variable "db_instance_class" {
  description = "Classe istanza RDS (es. db.t4g.micro per dev, db.m6g.large per prod)"
  type        = string
  default     = "db.t4g.micro"
}

variable "db_allocated_storage" {
  description = "Storage allocato in GB"
  type        = number
  default     = 20
}

variable "enable_multi_az" {
  description = "Abilita RDS Multi-AZ (failover automatico). Consigliato per prod"
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Giorni di retention dei backup automatici (0 = disabilitati)"
  type        = number
  default     = 1
}

variable "enable_deletion_protection" {
  description = "Deletion protection sull'istanza RDS"
  type        = bool
  default     = false
}

# ── ECS Fargate ──────────────────────────────────────────────────
variable "container_port" {
  description = "Porta esposta dal container (allineata a PORT nel Dockerfile)"
  type        = number
  default     = 8080
}

variable "task_cpu" {
  description = "CPU units del task Fargate (256 = 0.25 vCPU)"
  type        = number
  default     = 256
}

variable "task_memory" {
  description = "Memoria (MiB) del task Fargate"
  type        = number
  default     = 512
}

variable "desired_count" {
  description = "Numero di task ECS desiderati"
  type        = number
  default     = 1
}

variable "container_image" {
  description = "Immagine container iniziale (placeholder finché la CI non pubblica su ECR). Es. public.ecr.aws/docker/library/python:3.12-slim"
  type        = string
  default     = "public.ecr.aws/docker/library/python:3.12-slim"
}

# ── HTTPS / ALB ──────────────────────────────────────────────────
variable "certificate_arn" {
  description = "ARN certificato ACM per il listener HTTPS. Vuoto = solo listener HTTP:80 (dev)"
  type        = string
  default     = ""
}

# ── Cognito ──────────────────────────────────────────────────────
variable "cognito_callback_urls" {
  description = "URL di callback OAuth2 autorizzati per il client Cognito"
  type        = list(string)
  default     = ["http://localhost:3000/callback"]
}

variable "cognito_logout_urls" {
  description = "URL di logout autorizzati per il client Cognito"
  type        = list(string)
  default     = ["http://localhost:3000"]
}
