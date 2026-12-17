output "django_secret_key" {
  description = "Django secret key for the application"
  value       = random_password.django_secret_key.result
  sensitive   = true
}

output "django_admin_password" {
  description = "Django admin password"
  value       = random_password.django_admin_password.result
  sensitive   = true
}

output "metabase_encryption_secret_key" {
  description = "Metabase encryption secret key"
  value       = random_password.metabase_encryption_secret_key.result
  sensitive   = true
}

output "medispeak_secret_key_base" {
  description = "Rails SECRET_KEY_BASE for medispeak"
  value       = random_password.medispeak_secret_key_base.result
  sensitive   = true
}

output "medispeak_admin_password" {
  description = "Password of the medispeak admin seeded on first boot (SEED_ADMIN_PASSWORD)"
  value       = random_password.medispeak_admin_password.result
  sensitive   = true
}

output "medispeak_ar_encryption_primary_key" {
  description = "Active Record Encryption primary key for medispeak"
  value       = random_password.medispeak_ar_encryption_primary_key.result
  sensitive   = true
}

output "medispeak_ar_encryption_deterministic_key" {
  description = "Active Record Encryption deterministic key for medispeak"
  value       = random_password.medispeak_ar_encryption_deterministic_key.result
  sensitive   = true
}

output "medispeak_ar_encryption_key_derivation_salt" {
  description = "Active Record Encryption key derivation salt for medispeak"
  value       = random_password.medispeak_ar_encryption_key_derivation_salt.result
  sensitive   = true
}
