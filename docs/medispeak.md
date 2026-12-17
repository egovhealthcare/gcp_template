# medispeak/backend on gcp_template

[medispeak/backend](https://github.com/medispeak/backend) is the scribe / EMR form-filling API that the CARE medispeak plug calls. This template deploys it next to CARE when `enable_medispeak = true`.

Mapped against upstream commit `982e1bb` (2026-12-12). Re-check this page when upgrading the image: upstream configuration is driven by env vars and `config/*.yml`, and either can change between releases.

## Dependency map

| Dependency | What medispeak needs | Where the template provides it |
|---|---|---|
| Container image | Ruby 3.4.1 / Rails 8.0. `Dockerfile` runs as uid 1000 behind Thruster. **Upstream publishes no image.** | `helm_config.medispeak.repository` / `tag`. The `helm_release.medispeak` precondition fails without them |
| Web process | Image default `./bin/thrust ./bin/rails server`, health check `GET /up` | `helm_charts/medispeak/templates/deployment-web.yaml`. Thruster listens on `HTTP_PORT=8080` (port 80 is not bindable as non-root) and proxies to Puma on `3000` |
| Background jobs | Solid Queue supervisor `bin/jobs`. Recurring `Metering::ReservationSweeperJob` every 5 min (`config/recurring.yml`). `JOB_CONCURRENCY` processes | `deployment-jobs.yaml`, with `helm_config.medispeak.jobs_replica_count` (default 1; DigitalOcean production runs 2) and `job_concurrency`. Chart defaults are sized from 30 days of DigitalOcean production: workers use ~7% of a vCPU but 0.85–1 GB each, so jobs request 1Gi with a 1536Mi limit; web requests 100m / 512Mi with a 1Gi limit. No CPU limits. Raising the count is safe: each supervisor runs a scheduler, and Solid Queue deduplicates recurring runs |
| Migrations | `bin/rails db:prepare` across all four databases | On web pod start, the same way as `care_be`: the web Deployment keeps the image's default command, so `bin/docker-entrypoint` runs `db:prepare` before Puma starts. It does nothing when no migrations are pending, and Rails' Postgres advisory lock stops two pods migrating at once during a rollout. On a first install the jobs pod restarts until the web pod has loaded the queue schema. `migration-job.yaml` (`migrationJob.enabled`, off by default) can also run it as a `post-install,post-upgrade` hook, matching `care_be` |
| PostgreSQL | Four databases in production: primary, `cache`, `queue` (Solid Queue), `cable` (Solid Cable) | The CARE Cloud SQL instance (`infra/cloud-sql.tf`): `medispeak_<env>`, `medispeak_<env>_cache`, `medispeak_<env>_queue`, `medispeak_<env>_cable`, user `medispeak_<env>_user`. They are created for every environment, whatever the flag, so disabling it never drops data. Their names are passed as `DATABASE_URL`, `CACHE_DATABASE_URL`, `QUEUE_DATABASE_URL` and `CABLE_DATABASE_URL`, which override the hardcoded names in upstream `config/database.yml` |
| Object storage | Active Storage on an S3-compatible service. Holds audio chunks, transcript segments and uploaded documents (PHI) | A CMEK bucket `{org}-{env}-{app}-medispeak` on KMS key `medispeak-key`, with uniform access and public access prevention (`infra/gcs.tf`). Access uses the HMAC key of the dedicated `medispeak` SA (`infra/medispeak-sa.tf`), which has `roles/storage.objectUser` on this bucket only (no access to the CARE patient, facility or DICOM buckets; only the Cloud Storage service agent can use `medispeak-key`), through the `minio` Active Storage service: `MINIO_ENDPOINT=https://storage.googleapis.com`, plus `AWS_REQUEST_CHECKSUM_CALCULATION` and `AWS_RESPONSE_CHECKSUM_VALIDATION` set to `when_required`, because aws-sdk-s3 1.227 sends checksums that GCS rejects |
| `SECRET_KEY_BASE` | Rails secret. We don't hold upstream's `RAILS_MASTER_KEY` | `random_password.medispeak_secret_key_base` in `KMS/secrets.tf` |
| Active Record Encryption | `AR_ENCRYPTION_PRIMARY_KEY`, `AR_ENCRYPTION_DETERMINISTIC_KEY`, `AR_ENCRYPTION_KEY_DERIVATION_SALT`. These encrypt `AiProvider#api_key` in the database | `KMS/secrets.tf`, with `prevent_destroy`. **Never rotate them**: every stored provider key would become unreadable |
| LLM / ASR providers (in-region) | `vertex_ai` provider (upstream [#100](https://github.com/medispeak/backend/pull/100), merged as `4e7eb16`): ASR through Gemini `generateContent`, structuring and OCR through Vertex's regional OpenAI-compatible endpoint. It authenticates with a service-account key: the provider row's `api_key`, else `VERTEX_AI_CREDENTIALS` ([#102](https://github.com/medispeak/backend/pull/102), open). The region comes from `VERTEX_AI_LOCATION` unless an assignment or provider `base_url` overrides it. | `infra/medispeak-sa.tf`: the same `medispeak` SA has `roles/aiplatform.user` and an exported JSON key (same shape as the Scribe SA). The key goes into `medispeak-secret` as `VERTEX_AI_CREDENTIALS`; `VERTEX_AI_PROJECT = var.project_id` and `VERTEX_AI_LOCATION = var.region` go into the ConfigMap. Calls go to `<region>-aiplatform.googleapis.com` |
| LLM / ASR providers (global) | Also configured in the database, with an ENV fallback: `OPENAI_ACCESS_TOKEN`, `OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `AZURE_FOUNDRY_*`, Sarvam. **These process data outside India**: leave them unset, and don't create provider rows for them, where data must stay in-region | `var.medispeak_additional_secrets` (sensitive) → `medispeak-secret`. Outbound calls leave through the existing Cloud NAT IP |
| ffmpeg | Optional. Only the Azure Foundry MAI-Transcribe adapter uses it, to remux browser WebM to Ogg. ASR billing does not depend on it: upstream disables the ffprobe audio analyzer, and duration comes from the WAV header or a byte-rate estimate. The app looks in `FFMPEG_BIN`, then `vendor/ffmpeg/ffmpeg`, then `PATH`. Upstream's current Dockerfile does not include it; `Dockerfile.prod` in [#103](https://github.com/medispeak/backend/pull/103) adds a static build | Nothing is needed for the `vertex_ai` provider. For Azure MAI, use an image built from #103's `Dockerfile.prod`, or set `helm_config.medispeak.ffmpeg_bin` |
| Cache / rate limiting | `Rails.cache` is an in-process `memory_store`. rack-attack counters are per process | No Redis needed. Keep `web_replica_count = 1`: N replicas allow N × the per-account rpm |
| Ingress / TLS | `force_ssl` + `assume_ssl` (TLS is terminated at the load balancer). CORS `*` on `/api/*` only | HTTPRoute on `medispeak_domain_name` through the shared Gateway. Cloud Armor applies at the Gateway; with `enable_cloud_armor`, `infra/cloudarmour.tf` also rate-limits POSTs to `/users/*` (sign-in, sign-up, password reset) to 10 per minute per IP, because Devise has no lockout. One cert-manager certificate per domain is added via `all_domains`. Backend timeout is 300s for uploads |

## Resources by module

| Module | Always created | Only when `enable_medispeak = true` |
|---|---|---|
| `KMS/` | `medispeak-key`; `SECRET_KEY_BASE`, the three AR encryption keys, and the seeded admin's password (`SEED_ADMIN_PASSWORD`) | none |
| `infra/` | The 4 databases and the user, plus the DB password | The bucket and its KMS IAM; the `medispeak` SA with `objectUser` on that bucket, `aiplatform.user`, a JSON key (Vertex) and an HMAC key (storage) |
| `deploy/` | none | `medispeak-secret`, `helm_release.medispeak`, and the domain certificate |

## Enabling it for an environment

1. Build and push an image from medispeak/backend (see open items). It must include `4e7eb16` (#100) for the `vertex_ai` provider. It should also include #102, so the provider can read `VERTEX_AI_CREDENTIALS`.
2. In the env tfvars (`make pull-tfvars` first), set:
   - `enable_medispeak = true`
   - `medispeak_domain_name = ["medispeak.<domain>"]`
   - `helm_config.medispeak = { repository = "...", tag = "..." }`
   - No provider API keys: Vertex uses the service account created in `infra/`. Only add `medispeak_additional_secrets` for providers you are allowed to use outside the region.

   Then run `make push-tfvars`.
3. Point DNS for the domain at the Gateway IP.
4. Apply `KMS/`, then `infra/`, then `deploy/`. `deploy/` fails its precondition if the KMS or infra outputs are missing.
5. Check:
   - The web pod is Ready: `kubectl -n <ns> logs deploy/medispeak-web` shows `db:prepare` completed before Puma started.
   - `curl https://medispeak.<domain>/up` returns 200.
   - `kubectl -n <ns> logs deploy/medispeak-jobs` shows the Solid Queue supervisor.
6. Sign in at `https://medispeak.<domain>` as the seeded admin:
   - **Email:** `SEED_ADMIN_EMAIL` from `medispeak_additional_secrets` (`admin@example.com` if unset).
   - **Password:** `tofu output -raw medispeak_admin_password` in `KMS/`, generated per environment.

   The admin is seeded only on the first boot against an empty database, by an image that includes medispeak/backend#103. A restored DigitalOcean database keeps its existing logins. Create further users and accounts as described in upstream `docs/configuration.md`.
7. Set up Vertex AI in the medispeak admin:
   - **AI Providers → New:** name `Vertex AI`, kind `vertex_ai`, base URL `https://<region>-aiplatform.googleapis.com` (for example `asia-south1`).
   - **API key:** leave it blank when the image includes #102; the pod then uses `VERTEX_AI_CREDENTIALS`. With #100 only, paste the key from `tofu output -raw medispeak_sa_key_b64` in `infra/`. Raw or base64 JSON both work.
   - **AI Models:** add the models you need under this provider. #102's seeds use `gemini-3.5-flash-lite` (ASR: `accepts_audio`, `can_transcribe`) and `google/gemini-3.5-flash-lite` (structuring and OCR: `can_structure`, `supports_json_schema`, `supports_vision`, `supports_pdf`).
   - **Model Assignments:** assign the System-scope `asr`, `structuring` and `ocr` functions to those models, replacing the OpenAI and OpenRouter defaults.
   - **Check:** run one scribe session, then confirm in Cloud Logging that the `aiplatform.googleapis.com` requests for the `medispeak` SA were served from your region.

## Open items

- **Image.** Upstream PR [#103](https://github.com/medispeak/backend/pull/103) is open: a GHCR publish on every push to `main` (tags `latest-<run number>` and `latest`), a `Dockerfile.prod` (production defaults, Ruby 3.4.13, static ffmpeg, no development or test gems) and the `SEED_ADMIN_*` seeds. Until it merges, use an image from a fork that carries it. Pin a `latest-<n>` tag in `helm_config.medispeak.tag`, not `latest`. The template only consumes `repository` and `tag`.
- **Data residency.** With only the `vertex_ai` provider configured, model calls stay in `var.region`. Medispeak does not enforce this: a provider row pointing at OpenAI, OpenRouter or the Gemini API, or an `OPENAI_ACCESS_TOKEN` in the environment, would send audio and transcripts abroad. The System-scope default assignments in upstream seeds point at OpenAI and OpenRouter, so replace them (step 7). Vertex translate mode isn't supported: #100 refuses `:translate` and falls back to the assignment's fallback model.
- **Model availability per region.** Check that every model you assign is served in your region before switching assignments. Vertex returns 404 for a model that isn't. Gemini Transcribe models are only served from `global`, so don't use them for in-region ASR.
- **Long-lived SA keys.** Like Scribe, the `medispeak` SA has an exported JSON key (Vertex) and an HMAC key (storage); both sit in `infra/` state and in the Kubernetes Secret. To rotate them, run `tofu apply -replace='google_service_account_key.medispeak[0]' -replace='google_storage_hmac_key.medispeak[0]'` in `infra/`, then apply `deploy/`; the checksum annotation restarts the pods. Workload Identity would remove the key, but the upstream adapter only accepts key JSON today.
- **Cloud Armor.** OWASP preconfigured rules inspect request bodies. Watch for false positives on large JSON or multipart audio uploads after enabling, and add exclusions in `infra/cloudarmour.tf` if needed.
- **Migration from the existing DigitalOcean deployment** (pg_dump of the 4 databases, plus a Spaces → GCS copy keeping the Active Storage keys) is not covered here.
- **Gateway certificate limit.** Each medispeak domain uses one of the 15 HTTPS listener certificates.
