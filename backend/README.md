# Commensys Backend API (`backend/`)

Modular FastAPI Core (`backend.app`) implementing community incident/SOS intake, JWT + `scrypt$` + Resend Email OTP authentication, multi-volunteer offer/claim concurrency locks, non-blocking Laya SystemOne triage, spatio-temporal DBSCAN clustering, OSRM routing, 3-tier Neon PostgreSQL + Upstash Redis persistence, Cloudflare R2 media offload, and `5 km` radius-scoped cross-worker WebSocket fanout.

> **Governance & Contracts:** Always read [`AGENTS.md`](../AGENTS.md), [`CONSTRAINT.md`](../CONSTRAINT.md), and [`DocsArchive/INTEGRATION_CONTRACTS.md`](../DocsArchive/INTEGRATION_CONTRACTS.md) before modifying backend modules.

---

## 1. Modular Package Map (`<= 350 LOC`, `<= 20` Files/Dir)

Every file inside `backend/app/` obeys cohesive modularity (**`<= 350 LOC`**, target `<= 250 LOC`, **`<= 20` direct files per directory**, zero line-cramming, `ruff format --check` + `ruff check` + `mypy --follow-imports=silent backend/app` across 100% of backend modules via `test_architecture_and_modularity.py` and CI), importing strictly with canonical `backend.app.*` paths:

- **`backend/app/main.py` + `runtime/`:** Thin FastAPI entrypoint, FastAPI `app.state` DI container (`app_factory.py`), ingress security middleware registration, `lifespan` orchestration, `RouterRuntime` wiring, and backwards-compatible test exports.
- **`backend/app/routers/`:**
  - `accounts/`: `auth_session_router.py`, `admin_accounts_router.py`, `dummy_users_router.py` (blocked with `403` when `is_production_env` is true), `notifications_router.py`.
  - `incidents/`: `intake_router.py`, `intake_ops.py`, `volunteer_router.py`, `offer_ops.py`, `decision_ops.py`, `resolution_router.py` (includes ETA & responder telemetry endpoints), `resolution_ops.py`, `lifecycle_ops.py`.
  - `ops/`: `health_router.py` (includes `/ws/alerts`, `/ws/cad`, and zero-`.html` dynamic entry shells on `/`, `/admin`, `/volunteer`), `clusters_router.py`, `media_router.py`, `moderation_router.py`, `presence_router.py`, `routing_router.py`, `triage_router.py`.
  - Top-level routers: `admin_security_router.py` (includes `/api/admin/devices/*` Ed25519 registry), `audit_router.py`, `auth_profile_router.py`, `directory_router.py`, `ticket_presentation.py`, `runtime.py`.
- **`backend/app/workflow/`:** Ticket state machine (`tickets.py`, `constants.py`, `pipeline.py`), `commit_guard.py`, deadlock-free `ticket_locks.py`, `idempotency_guard.py` (includes Rule C single-broadcast guard & media rollback), and anti-starvation `pending_sweeper.py` (sorted `(fails, -created, id)` + exponential failure backoff up to `600s` + concurrent batch workers).
- **`backend/app/persistence/`:** `StateStore` parity across `sqlite/` (`SQLiteStateStore`) and `postgres/` (`PostgresStateStore`, `spatial_queries.py` using PostGIS `ST_DWithin` radius & polygon queries), `db.py` (`ConnectionPool`, URL normalization, & pool sizing), `health_probes.py` (with debounce micro-cache), and logged `media_blob_store.py`. Migrations live in [`migrations/`](migrations/) (`000_init_roles.sql` through `011_reported_accounts_dispatch_and_archive.sql` + `v2/012_optimistic_version_and_delta_sync.sql`).
- **`backend/app/cache/`:** 3-Tier Redis architecture (`redis_client.py`, `transport/` Upstash REST `/pipeline` + RESP2 TLS, `memory/` bounded `MemoryRedisFallback` + Lua atomic scripts, `invariants/` footprint purge & union self-healing, `canonical_fallback_store.py`, `session_cache.py` hosting session & directory micro-caches).
- **`backend/app/media/`:** Magic-byte validation, hot L1/L2 blob cache & HTTP `Range` `206` streaming (`hot_cache.py`), AWS SigV4 Cloudflare R2 S3 adapter (`r2_adapter.py`), disk/R2 storage orchestration (`storage.py`), incident multi-media & `O(1)` photo metadata (`incident_media.py`), video codec/optimization (`video_optimizer.py`), Voice STT & photo context enrichment (`media_enrichment.py`), logged DB telemetry (`get_media_blob_metrics()`), and terminal TTL retention GC (`retention.py`).
- **`backend/app/realtime/`:** `IncidentBroadcaster` with `5 km` spatial scoping & `_scope`/exact coordinate stripping (`broadcaster.py`), WebSocket ingress & multi-worker subscriber presence (`ws_alerts.py`), cross-worker Redis Pub/Sub fanout & typed state sync (`redis_fanout.py`), `volunteer_queue.py` (with priority card stripes), and `offer_sync.py` (with in-app assignment delivery recording).
- **`backend/app/triage/`:** Non-blocking `enrich_runner.py`, pooled `laya_client.py` (with zero-delay micro-batch coalescer), bilingual `/v1/systemone` & `/batch` builder (`laya_systemone_schema.py`), calibrated `laya_normalizer.py` (`TEMPERATURE_SCALE=1.65`), heuristic fallback & pipeline (`ai_pipeline.py`), and DBSCAN clustering (`clustering.py`: `eps_m=150.0`, `window_minutes=30`, `min_samples=2`; `cluster_linker.py`).
- **`backend/app/auth/`, `admin/`, `audit/`, `moderation/`, `presence/`, `routing/` (+ `geocoder/`), `schema_models/`, `security_guard/`:** JWT/`scrypt$`/Resend OTP adapter (mocked locally until connected)/single-use JIT tokens, AES-256-GCM credential vault & package bundler (`package_bundler.py`), tamper-evident audit logging & forensics (`hash_chain.py`), moderation queue, GPS presence & coordinate redaction (`COARSE_DECIMALS=3`), multi-profile OSRM (`:5000–:5002`) + TomTom + L2 route cache & Indonesian geocoder (`geo_router.py`), Pydantic v2 schemas (`extra="forbid"`), and L7 payload/XSS/CSRF/SSRF security middleware.

---

## 2. Configuration & Key Environment Flags

Canonical settings are declared in [`app/config.py`](app/config.py) and loaded from gitignored `.env` / `.env.local` (`.env.example` and `render.yaml` are purged):

| Variable | Default | Purpose |
|---|---|---|
| `STATE_BACKEND` | `sqlite` | Persistence backend (`sqlite` or `postgres` for Neon/PostGIS) |
| `BROADCAST_RADIUS_M` | `5000.0` | Default spatial radius cutoff (meters) for volunteer REST queues and WS broadcast frames |
| `MEDIA_STORAGE_BACKEND` | `auto` | Uses Cloudflare R2 (`r2_adapter.py`) when configured, otherwise `local_db` |
| `REDIS_PUBSUB_ENABLED` | `true` | Enables cross-worker WS & state sync Pub/Sub when remote Redis is live (no-op in isolated memory tests) |
| `MEDIA_RETENTION_HOURS` | `168` | TTL (hours) before background GC deletes blobs/objects of expired `resolved`/`cancelled` incidents |
| `TRIAGE_SWEEP_INTERVAL_S` | `30.0` | Background maintenance interval (seconds) for stalled `pending` triage, promotion, and media retention |
| `HITL_BLOCK_OFFER_WHILE_PENDING` | `false` | When `true`, blocks admin assignment offers with HTTP `409` while Laya triage is still `pending` |

---

## 3. Running & Testing

```powershell
# Start API from repository root
.\.venv\Scripts\python.exe -B -m uvicorn backend.app.main:app --reload --port 8000

# Apply PostgreSQL/PostGIS migrations (000..011 + v2/012; auto-resolves via NEON_API_KEY if --dsn omitted)
.\.venv\Scripts\python.exe -B backend\scripts\apply_migrations.py --use-neon-api --check-api-keys

# Clean/audit centralized .pycache pipeline
.\.venv\Scripts\python.exe -B backend\scripts\clean_pycache.py

# Run complete backend test suite (SQLite + MemoryRedisFallback via test/conftest.py)
.\.venv\Scripts\python.exe -B -m pytest -q
```

> Local automated tests always isolate onto temporary SQLite and `MemoryRedisFallback` via [`test/conftest.py`](../test/conftest.py); CI validates live PostgreSQL/PostGIS (`postgis/postgis:16-3.5`) migrations and spatial queries in [`.github/workflows/ci.yml`](../.github/workflows/ci.yml).
