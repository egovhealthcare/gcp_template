resource "random_password" "django_secret_key" {
  length  = 32
  special = true
}

resource "random_password" "django_admin_password" {
  length  = 16
  special = false
}

resource "random_password" "metabase_encryption_secret_key" {
  length  = 32
  special = false
}

# medispeak/backend: created for every environment so toggling the flag never rotates them.

resource "random_password" "medispeak_secret_key_base" {
  length  = 128
  special = false
}

# Seeded admin password (SEED_ADMIN_PASSWORD); only used when the admin is first created.
resource "random_password" "medispeak_admin_password" {
  length  = 24
  special = false
}

# Encrypt stored provider API keys: never rotate or destroy them.
resource "random_password" "medispeak_ar_encryption_primary_key" {
  length  = 32
  special = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "random_password" "medispeak_ar_encryption_deterministic_key" {
  length  = 32
  special = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "random_password" "medispeak_ar_encryption_key_derivation_salt" {
  length  = 32
  special = false

  lifecycle {
    prevent_destroy = true
  }
}
