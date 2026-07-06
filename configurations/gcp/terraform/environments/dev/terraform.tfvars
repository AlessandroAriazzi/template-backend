# ==============================================
# VARIABILI AMBIENTE DEV
# Modifica questi valori prima di eseguire:
#   terraform -chdir=terraform/environments/dev init
#   terraform -chdir=terraform/environments/dev apply
# ==============================================

project_id = "your-project-id"
region     = "europe-west1"
app_name   = "your-app"
db_name    = "your_database"
db_tier    = "db-g1-small"
office_ip  = ""  # Es: "203.0.113.10" — autorizza accesso diretto da DBeaver/psql

# Bucket GCS per allegati applicativi (opzionale — lascia vuoto per non creare)
# attachments_bucket_name  = "your-project-id-attachments-dev"
# attachments_cors_origins = ["http://localhost:3000", "http://localhost:5173"]
