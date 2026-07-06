# ==============================================
# VARIABILI AMBIENTE PROD
# Modifica questi valori prima di eseguire:
#   terraform -chdir=terraform/environments/prod init
#   terraform -chdir=terraform/environments/prod apply
# ==============================================

project_id = "your-project-id"
region     = "europe-west1"
app_name   = "your-app"
db_name    = "your_database"
db_tier    = "db-g1-small"      # Scalare in base al carico: db-n1-standard-1, db-n1-standard-2, ...

# VPC
subnet_range = "10.0.0.0/26"   # /26 = ~50 istanze Cloud Run; aumenta a /25 o /24 se necessario

# IP pubblico — false di default, preferire sempre Cloud SQL Auth Proxy
# Se true, office_ip è obbligatorio
enable_public_ip = false
office_ip        = ""           # Es: "203.0.113.10"

# Bucket GCS per allegati applicativi (opzionale — lascia vuoto per non creare)
# attachments_bucket_name  = "your-project-id-attachments-prod"
# attachments_cors_origins = ["https://your-app.web.app", "https://your-app.firebaseapp.com"]
