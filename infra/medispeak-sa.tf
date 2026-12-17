locals {
  medispeak_sa_name = coalesce(var.medispeak_sa_name, "medispeak")
}

# One SA for medispeak: objectUser on its bucket (HMAC key) and aiplatform.user (JSON key).
resource "google_service_account" "medispeak" {
  count = var.enable_medispeak ? 1 : 0

  project      = var.project_id
  account_id   = local.medispeak_sa_name
  display_name = "medispeak (${var.environment})"
  description  = "medispeak/backend: its own Active Storage bucket and Vertex AI (ASR, structuring, OCR)"
}

resource "google_project_iam_member" "medispeak_aiplatform_user" {
  count = var.enable_medispeak ? 1 : 0

  project = var.project_id
  role    = "roles/aiplatform.user"
  member  = "serviceAccount:${google_service_account.medispeak[0].email}"
}

# Vertex AI credentials (service-account JSON, base64-encoded by the provider).
resource "google_service_account_key" "medispeak" {
  count = var.enable_medispeak ? 1 : 0

  service_account_id = google_service_account.medispeak[0].name
}

# Active Storage credentials for the medispeak bucket.
resource "google_storage_hmac_key" "medispeak" {
  count = var.enable_medispeak ? 1 : 0

  project               = var.project_id
  service_account_email = google_service_account.medispeak[0].email
}
