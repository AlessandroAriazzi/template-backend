variable "region" {
  description = "Regione AWS"
  type        = string
  default     = "eu-west-1"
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

variable "db_instance_class" {
  description = "Classe istanza RDS per prod"
  type        = string
  default     = "db.m6g.large"
}

variable "certificate_arn" {
  description = "ARN certificato ACM per il listener HTTPS dell'ALB"
  type        = string
  default     = ""
}

variable "cognito_callback_urls" {
  description = "URL di callback OAuth2 per il client Cognito"
  type        = list(string)
}

variable "cognito_logout_urls" {
  description = "URL di logout per il client Cognito"
  type        = list(string)
}
