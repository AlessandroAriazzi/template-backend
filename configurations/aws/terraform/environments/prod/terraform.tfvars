# Valori prod — sicuri da committare (nessun segreto).
region            = "eu-west-1"
app_name          = "your-app"
db_name           = "app"
db_instance_class = "db.m6g.large"

# ARN certificato ACM (obbligatorio per HTTPS in prod). Vuoto = solo HTTP:80.
certificate_arn = ""

cognito_callback_urls = ["https://your-app.example.com/callback"]
cognito_logout_urls   = ["https://your-app.example.com"]
