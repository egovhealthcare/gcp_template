# Project Guidelines

## Overview

This repository contains GCP infrastructure-as-code for [CARE](README.md), built with OpenTofu and Helm on Google Kubernetes Engine (GKE).

## Architecture

Modules must be applied in the following order:

| Order | Module | Purpose |
|-------|--------|---------|
| 1 | `pre-infra/` | Project bootstrap: API enablement, optional DNS zone |
| 2 | `KMS/` | Key ring, encryption keys, and application secrets (`django_secret_key`, `django_admin_password`, `metabase_encryption_secret_key`, and the medispeak `SECRET_KEY_BASE` / Active Record Encryption keys / seeded admin password via `random_password`) |
| 3 | `infra/` | VPC, GKE, Cloud SQL, GCS buckets, Cloud Armor, GitHub WIF |
| 4 | `deploy/` | Kubernetes namespace, secrets, Helm releases |

The `infra/` module references KMS keys created by `KMS/`. The `deploy/` module reads remote state from `infra` (prefix `infra`) and `KMS` (prefix `keys`) via `terraform_remote_state` data sources in `deploy/init.tf`.

## Build and Deploy

Each module directory contains a Makefile with the following targets:

| Target | Description |
|--------|-------------|
| `make init` | Initialize OpenTofu with GCS backend |
| `make pull-tfvars` | Pull tfvars from Secret Manager (shows a diff, asks to confirm) |
| `make push-tfvars` | Push local tfvars to Secret Manager (shows a diff, asks to confirm) |
| `make plan` | Generate an execution plan |
| `make deploy` | Apply infrastructure changes |
| `make destroy` | Tear down resources |
| `make lint` | Format files recursively |

#### Tfvars Workflow

Always pull before making changes. The pull/push scripts fetch the remote secret, show a diff against your local file, and ask for confirmation before writing. The diff is hidden when `CI=true` (GitHub Actions sets this automatically) so secret values never land in CI logs.

- **Pull**: `make pull-tfvars` shows a diff (local → remote) and prompts before overwriting the local file. The prompt is skipped automatically when `CI=true`.
- **Push**: `make push-tfvars` shows a diff (remote → local) and prompts before uploading a new version (use `PUSH_YES=true` to skip the prompt in CI). It refuses to push if `project_id` in the file does not match the target project. If the Secret Manager secret does not exist yet, push creates it — so `make push-tfvars` is the required first step in a fresh project.
- `plan`/`deploy`/`destroy` all depend on `pull-tfvars` and auto-pull before running.

Typical edit flow:
```bash
make pull-tfvars          # review diff, confirm, pull latest from Secret Manager
# edit the local .tfvars file
make push-tfvars          # review diff, confirm, push
```

### Required Environment Variables

Set the following before running any target:

- `PROJECT_ID` (or `TF_VAR_project_id`)
- `ENV_NAME` (or `TF_VAR_environment` / `TF_VAR_env_name`)
- `BACKEND_BUCKET`

### State Backend Prefixes

| Module | Prefix |
|--------|--------|
| `pre-infra/` | `pre-infra` |
| `KMS/` | `keys` |
| `infra/` | `infra` |
| `deploy/` | `deploy-backend` |

> All modules use normal state locking.

## Configuration

All configuration is driven by tfvars files. See [environments/sample.tfvars](environments/sample.tfvars) for the complete variable shape.

- Real tfvars are stored in Secret Manager under the name `tofu-tfvars-<env>`.
- The `make pull-tfvars` target retrieves them to `../environments/<env>.tfvars`.
- Real tfvars must never be committed to the repository.

## Conventions

### Naming

Resource names follow the pattern `{org}-{app}-{environment}` with resource-specific suffixes. Any derived name can be overridden using the `coalesce(var.override, derived_default)` pattern.

### Shared Variables

The root `variables.tf` is symlinked into each module directory. Do not create separate copies. All variables, including deploy-specific ones (`helm_config`, `additional_secrets`, `additional_config_map_data`, `additional_plugs`, `enable_legacy_ingress`), are defined in this single file.

### Naming Overrides

The following optional variables override auto-derived resource names. All default to `null`:

`cluster_name`, `namespace_name`, `vpc_network_name`, `database_subnet_name`, `gke_subnet_name`, `pods_range_name`, `services_range_name`, `gateway_ip_name`, `legacy_ingress_ip_name`, `legacy_fe_ip_name`, `cloudsql_private_ip_name`, `nat_ip_address_name`, `proxy_only_subnet_name`, `scribe_sa_name`, `wif_sa_name`

> GCP subnet, network, cluster, and static IP names are immutable. Set any override you need **before** the first apply.

### Feature Flags

Boolean variables control optional infrastructure with `count` or `for_each`:

| Flag | Controls |
|------|----------|
| `enable_dicom` | DICOM stack (bucket, database, dcm4chee chart) |
| `enable_cloud_armor` | Cloud Armor security policies |
| `enable_github_wif` | GitHub Actions Workload Identity Federation |
| `enable_legacy_ingress` | Legacy GCE Ingress resources |
| `enable_dns_zone` | Cloud DNS managed zone |
| `enable_recaptcha` | Injection of reCAPTCHA keys into the CARE backend secret (the key itself is always provisioned) |
| `enable_jumphost` | Debian jumphost VM (**defaults to `true`**; creates a public-IP VM with `0.0.0.0/0` SSH and `prevent_destroy`) |
| `enable_scribe` | Vertex AI scribe service account and exported key |
| `enable_local_cors` | Adds `http://localhost:4000` to the backend CORS allowlist |
| `enable_celery_flower` | Celery Flower deployment, internal-only ClusterIP Service and a Managed Prometheus `PodMonitoring` on `/metrics` in the `care_be` chart, plus a `google_monitoring_dashboard` of Flower's worker/task metrics in `deploy/celery-flower-monitoring.tf` (defaults to `false`). Replicas, port and resources are fixed in the chart, not exposed as tfvars |
| `enable_medispeak` | medispeak/backend scribe API: CMEK bucket in `infra/gcs.tf`, a dedicated `medispeak-<env>` SA in `infra/medispeak-sa.tf` (objectUser on the medispeak bucket only + `aiplatform.user`; its HMAC key is the `MINIO_*` storage creds and its JSON key is `VERTEX_AI_CREDENTIALS`, with `VERTEX_AI_PROJECT`/`VERTEX_AI_LOCATION` = project/region), `medispeak-secret` and the `medispeak` chart (Rails web, which runs `db:prepare` on start through the image entrypoint, + Solid Queue worker; an optional `migrationJob` hook is off by default, like `care_be`) in `deploy/`. Its 4 databases, user, `medispeak-key` and secrets are created for every environment regardless of the flag. Full dependency map: [docs/medispeak.md](docs/medispeak.md) |

### reCAPTCHA

`infra/recaptcha.tf` provisions a `google_recaptcha_enterprise_key` for every environment. `var.enable_recaptcha` only controls whether `GOOGLE_RECAPTCHA_SITE_KEY` and `GOOGLE_RECAPTCHA_SECRET_KEY` are merged into `local.secret_data` in `deploy/locals.tf`, so turning the flag off never destroys a provisioned key.

- The key's `integration_type` is hardcoded to `CHECKBOX` in `infra/recaptcha.tf`. CARE FE renders a v2 checkbox (`react-google-recaptcha`, `g-recaptcha-response`), so that is the only value that works today.
- Allowed domains are `web_domain_name` + `api_domain_name` + `var.recaptcha_additional_domains`. All subdomains of a listed domain are allowed automatically.
- The provider does not export a secret key. The legacy secret (used by CARE's backend against `https://www.google.com/recaptcha/api/siteverify`) is read with a `data "http"` call to `projects.keys.retrieveLegacySecretKey`, authenticated with the access token from `data.google_client_config`. It only runs when `enable_recaptcha` is set, and a `postcondition` surfaces the API error on failure.
- IAM: the principal applying `infra/` always needs reCAPTCHA key create/update permissions because the key is provisioned regardless of the flag, plus `recaptchaenterprise.keys.retrievelegacysecretkey` once `enable_recaptcha` is set. `roles/recaptchaenterprise.admin` covers both. The GitHub WIF deployer applies `deploy/` only and needs nothing extra.
- The retrieved secret is stored in `infra/` state like every other provisioned credential, so it is readable via `tofu show -json` and `TF_LOG` output even though the module output is marked sensitive. Treat state and debug artifacts as secret-bearing.
- The frontend bakes `REACT_RECAPTCHA_SITE_KEY` in at build time and cannot read the Kubernetes secret. Read the site key with `tofu output recaptcha_site_key` in `infra/` and set it in the FE build environment. The site key and secret key must come from the **same key pair** — `siteverify` validates the browser token against the secret — so the FE rebuild and the `infra/` apply have to land together, or every login submission fails validation.
- Only `GOOGLE_RECAPTCHA_SECRET_KEY` is actually read by the backend (`config/ratelimit.py`). `GOOGLE_RECAPTCHA_SITE_KEY` is loaded into Django settings and never referenced; it is injected for parity with CARE's `.env.example`.
- The captcha only triggers through the rate limiter, which counts through the Django cache backed by `REDIS_URL`. Without Redis, or with `DISABLE_RATELIMIT=True`, the challenge never fires. Conversely, when rate limiting is active but `enable_recaptcha` is off, a throttled user is locked out for the whole window with no solvable challenge, because `validatecaptcha` always fails against an empty secret.

### Provider Versions

All modules pin: `google`/`google-beta` `~> 6.33`, `random ~> 3.7`, OpenTofu `~> 1.11`.

The `infra/` module additionally requires `http ~> 3.4` (reCAPTCHA legacy secret retrieval), `tls ~> 4.0` and `vancluever/acme ~> 2.0` (Google Public CA account registration).

The `deploy/` module additionally requires: `kubernetes ~> 2.0`, `helm ~> 2.0`, `tls ~> 4.0`, `local ~> 2.0`.

### Helm Value Injection

Helm values are defined as locals in `deploy/helm-values.tf` and passed directly to `helm_release` resources in `deploy/helm.tf` via `yamlencode()`. Chart-specific values are merged with `common_helm_values` (defined in `deploy/locals.tf`) at release time. File-based value generation under `deploy/generated_values/` is currently disabled.

Local charts: `gateway`, `redis`, `metabase`, `care_be`, `care_fe`, `dcm4chee`, `care_metrics_exporter`, `medispeak`.

Additionally, `cert-manager` (`v1.19.4` from `https://charts.jetstack.io`) is installed as a hard dependency for TLS and Gateway API integration. The Gateway Helm release depends on cert-manager being ready.

`care_metrics_exporter` uses Google Managed Service for Prometheus. Its chart creates a native `monitoring.googleapis.com/v1` `PodMonitoring`; do not replace it with a Prometheus Operator `ServiceMonitor`. The exporter receives only `CELERY_BROKER_URL` from the CARE backend Secret.

### Logging (data residency)

`infra/logging.tf` keeps logs in India by repointing the built-in `_Default` sink (adopted with an `import` block) to a CMEK-encrypted log bucket in `var.region`, encrypted with `logs-key` from `KMS/`. Every non-audit log (GKE, Cloud SQL, load balancer, Cloud Armor, VPC flow logs) lands there. The `_Required` bucket (Admin Activity / System Event audit logs) stays in `global`; GCP does not allow changing it. Load balancer request logging is enabled at 100% in each chart's `GCPBackendPolicy`. `sampleRate` is an integer out of 1,000,000, not a fraction.

### Frontend Security Headers

The `care_fe` HTTPRoute carries a `ResponseHeaderModifier` filter that sets `Content-Security-Policy`, `Cross-Origin-Opener-Policy`, `Cross-Origin-Resource-Policy` and `Cross-Origin-Embedder-Policy`, and removes the `Content-Security-Policy-Report-Only` header baked into the care_fe image. Defaults live in `helm_charts/care_fe/values.yaml` under `httpRoute.responseHeaders`; the CSP value is built by the `care-fe.csp` helper from `httpRoute.csp.allowedHosts`, which `deploy/helm-values.tf` fills with `web_domain_name` + `api_domain_name` + `dicom_domain_name` + `helm_config.care_frontend.csp_allowed_hosts` (plug CDNs, reCAPTCHA; default list in `variables.tf`). Per-env header overrides go in `helm_config.care_frontend.response_headers` (map, `""` drops a header) and `remove_response_headers`; only the keys given are changed. The CSP is deliberately permissive (`'unsafe-inline'`/`'unsafe-eval'`, plug CDN wildcards) because care_fe ships inline scripts and loads Module Federation plugs from Cloudflare Pages / GitHub Pages; tightening it is a care_fe build change, not a chart change. HSTS, `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy` and `Permissions-Policy` come from the image's nginx and are not managed here.

### External TLS Certificates

Optional variables allow injecting a wildcard TLS certificate instead of relying entirely on cert-manager:

- `external_tls_cert` / `external_tls_key` — PEM-encoded cert and key (both required or both null)
- `external_tls_base_domains` — list of base domains covered by the wildcard (required when cert is provided)

When provided, cert-manager only issues certificates for domains NOT covered by the wildcard.

### Gateway Certificates (cert-manager)

- **One certificate per domain.** `local.domain_certificates` in `deploy/helm-values.tf` creates one cert-manager `Certificate` per domain, named `{org}-{app}-{env}-{domain}` (non `[a-z0-9-]` characters become `-`; the Secret adds `-tls`). A domain that fails HTTP-01 only blocks its own certificate. Every Secret goes into the HTTPS listener's `certificateRefs` and the load balancer picks one by SNI.
- The listener takes at most 15 certificates, and two domains must not map to the same name (`a-b.x.org` / `a.b-x.org`). Preconditions on `helm_release.gateway` fail the plan for either.
- `kubernetes_secret.domain_tls_placeholder` creates each Secret once (`ignore_changes = all`) so the Gateway is valid before issuance. If the old multi-domain Secret `{org}-{app}-{env}-gateway-tls` exists, placeholders are copies of it, so HTTPS stays valid during migration. The `removed` block keeps that old Secret in the cluster; delete it by hand once every per-domain certificate is Ready.

### Certificate Authority Switch

`tls_certificate_issuer` selects the CA: `"letsencrypt"` (default) or `"google"` (Google Public CA, for domains whose CAA record only allows `pki.goog`). It applies to the whole environment.

For `"google"`:
- `acme_email` is required: Google rejects ACME accounts without a contact. When set, it is also used on the ClusterIssuer for both CAs.
- `pre-infra/` enables `publicca.googleapis.com`.
- `infra/public-ca.tf` creates an RSA account key, a single-use EAB key (`google_public_ca_external_account_key`), and registers the ACME account with `vancluever/acme` `acme_registration` in the **same apply**. The EAB key is consumed immediately, so its 7-day expiry only matters if that registration fails and is retried more than 7 days later (recover with the `-replace` below).
- `deploy/` writes the account key (infra output `acme_account_private_key`) into Secret `google-public-ca-account-key` in the `cert-manager` namespace, and the ClusterIssuer sets `disableAccountKeyGeneration: true`. A rebuilt cluster reuses the same account and never needs a new EAB key.
- The principal applying `infra/` needs `roles/publicca.externalAccountKeyCreator`. CAA records must allow `pki.goog`.
- Destroying `acme_registration` (for example, switching back to `letsencrypt`) deactivates the account at Google. Issued certificates keep working until they expire.
- `acme_registration` ignores changes to `email_address` and `external_account_binding`: any change would replace it, which deactivates the account, and a deactivated key cannot register again. Changing `acme_email` only updates the ClusterIssuer; cert-manager then updates the contact on the existing account.
- To start over with a new account: `tofu apply -replace='tls_private_key.acme_account[0]'` in `infra/`, then apply `deploy/` right away. This replaces the EAB key and the registration with it. Never `-replace` only the EAB key or the registration: that deactivates the account without a new key to register.

Switching CA renames the ClusterIssuer (`letsencrypt-prod` ↔ `google-public-ca`), which makes cert-manager reissue every certificate. The old certificates keep serving until the new ones are Ready.

- To `google`: apply `pre-infra/` → `infra/` → `deploy/`.
- Back to `letsencrypt`: apply `deploy/` first and wait until every certificate is Ready, then `infra/` (which deactivates the Google account). The reverse order leaves the ClusterIssuer on a deactivated account, so renewals fail until `deploy/` runs.
- A ClusterIssuer deleted by hand is not recreated by Tofu (the Helm release is unchanged). Restore it with `helm upgrade gateway helm_charts/gateway -n <namespace> --reuse-values`.

### Helm Config Variable Shape

`var.helm_config` is an object containing non-DICOM image settings plus optional replica, resource, and rollout overrides. Resource overrides must be complete Kubernetes resource blocks; use `limits.cpu = null` to explicitly remove a CPU limit.

```hcl
helm_config = {
  deployment_strategy = "Recreate"
  care_backend  = { repository = "...", tag = "...", api_replica_count = 1 }
  care_frontend = { repository = "...", tag = "...", replica_count = 1 }
  metabase      = { repository = "...", tag = "...", replica_count = 1 }
  redis         = { repository = "...", tag = "...", replica_count = 1 }
}
```

### Checksum-Based Pod Restarts

Pod annotations include checksums computed from secret and config data (`sha256(jsonencode(...))`). When secret or config map values change, the checksum changes, triggering a rolling restart without manual intervention.
Chart hashes (`local.chart_hashes`) skip dotfiles and dot-directories except `.helmignore`, so `.terragrunt-source-manifest`, `.DS_Store` and editor swap files never change the `chartHash` annotation between machines or runners.

### Helm Charts

Charts are located under `helm_charts/`. Refer to [.github/instructions/helm.instructions.md](.github/instructions/helm.instructions.md) for detailed conventions. All charts share an identical `_helpers.tpl` pattern for naming, labels, and service account helpers. `care_be` also defines `care-be.image` and `care-be.envBlocks`, which every backend workload (API, worker, beat, Flower, migration job) uses. `medispeak` defines the same two helpers (`medispeak.image`, `medispeak.envBlocks`) for its web, jobs and migration workloads. Put image or env/envFrom changes there instead of in individual templates.

## Infrastructure Components

| Component | Description |
|-----------|-------------|
| **GKE** | Zonal cluster (`regional = false`, `zones = [var.zone]`) with Gateway API, Workload Identity, DNS-only control plane endpoint (`terraform-google-modules/kubernetes-engine/google` ~> 38.0) |
| **Cloud SQL** | Two PostgreSQL 17 Enterprise instances (primary + Metabase), private IP, optional read replicas |
| **GCS Buckets** | Three CMEK-encrypted buckets (patient, facility, DICOM) with HMAC access |
| **Cloud Armor** | Regional security policy with OWASP rules and geo-blocking |
| **Jumphost** | Debian 13 VM with OpenTofu pre-installed (`infra/jumphost.tf`) |
| **GitHub WIF** | Workload Identity Federation for GitHub Actions CI/CD |

## Secrets Flow

```
infra/ (DB passwords, HMAC keys, reCAPTCHA keys) ──┐
                                                    ├──→ deploy/locals.tf (secret maps) ──→ kubernetes_secret ──→ Pods
KMS/ (Django secrets, Metabase key, medispeak keys) ┘
```

Three secret maps in `deploy/locals.tf`:
- `secret_data` — CARE backend (DB creds, GCS keys, Redis URL, Django secrets, JWKS) + `var.additional_secrets` + reCAPTCHA keys when `enable_recaptcha`
- `metabase_secret_data` — Metabase DB connection + encryption key
- `dicom_secret_data` — DICOM DB + LDAP + GCS (conditional on `enable_dicom`)
- `medispeak_secret_data` — medispeak DB URLs (primary/cache/queue/cable), `SECRET_KEY_BASE`, AR encryption keys, `SEED_ADMIN_PASSWORD` (the email, `SEED_ADMIN_EMAIL`, is set by hand in `medispeak_additional_secrets`), the `medispeak-<env>` SA's HMAC key and JSON key (`VERTEX_AI_CREDENTIALS`) + `var.medispeak_additional_secrets` (conditional on `enable_medispeak`). Non-secret config is `medispeak_config_data`, rendered into the chart ConfigMap

The deploy module also generates `random_password.ldap_admin_password` for the dcm4chee LDAP stack.

## Provider Authentication (deploy module)

The `deploy/` module authenticates to GKE using:
- `gke_dns_endpoint` (DNS-based control plane endpoint) from `infra` remote state
- Access token from `data.google_client_config`

Valid GCP credentials with cluster access are required.

## Pitfalls

- Module apply order is strict. Applying out of order will fail.
- Never commit real tfvars files. Store them in Secret Manager.
- Ensure correct value types in tfvars: numbers as numbers, booleans as booleans.
- The `variables.tf` files in module directories are symlinks. Edit only the root copy.
- To add new secrets, update `local.secret_data` in `deploy/locals.tf`. The `kubernetes_secret` in `deploy/secrets.tf` reads from that map automatically.
- `additional_config_map_data` injects entries into the backend ConfigMap. `additional_secrets` injects entries into the Kubernetes Secret.
- `additional_plugs` is a top-level string tfvar (JSON-encoded array) that is overwritten by the deploy pipeline from each env's `build/care/care.env` `ADDITIONAL_PLUGS` line on every run. It is injected into the backend ConfigMap as `ADDITIONAL_PLUGS`. Edit it in the deploy-states repo, not in the tfvars secret. Do not also set `ADDITIONAL_PLUGS` inside `additional_config_map_data` — that would override the top-level value. Do not nest it under `additional_config_map_data` either; `hcledit` cannot patch nested keys.
- `external_tls_cert` and `external_tls_key` must both be set or both null.
- `enable_dicom` requires `dicom_domain_name` to be non-empty.
- `enable_medispeak` requires `medispeak_domain_name`. `helm_config.medispeak.repository`/`tag` default to `ghcr.io/medispeak/backend:latest-11`; override with another `latest-<n>` tag, never `latest`. Apply `pre-infra/` (enables `aiplatform.googleapis.com`) → `KMS/` → `infra/` → `deploy/` after enabling; the `kubernetes_secret.medispeak` precondition fails otherwise.
- Never replace the `random_password.medispeak_ar_encryption_*` resources in `KMS/`: they decrypt the provider API keys stored in the medispeak database. They carry `prevent_destroy`.
- Keep `helm_config.medispeak.web_replica_count` at 1 unless rate limits are re-budgeted: medispeak's rack-attack counters live in an in-process cache, so N replicas allow N × the per-account rpm.
- `service_account_email` must match `*.gserviceaccount.com`.
- Changing the hardcoded `integration_type` in `infra/recaptcha.tf` replaces the key, so the site key changes and the frontend build must be updated.
- `data.http.recaptcha_legacy_secret` only runs when `enable_recaptcha` is set. It needs `roles/recaptchaenterprise.admin` on the applying principal, and re-runs on every `infra/` plan.
- `enable_recaptcha` is read by both `infra/` and `deploy/`. Apply `infra/` first after enabling it, otherwise the `kubernetes_secret.care_backend` precondition fails because the outputs are still null.
- Existing environments must re-apply `pre-infra/` before the next `infra/` apply. The key is provisioned unconditionally, so `infra/` fails if `recaptchaenterprise.googleapis.com` has not been enabled.
