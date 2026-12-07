# Commensys Architecture Overview (`ARCHITECTURE.md`)

Commensys is a multi-surface community incident-reporting, non-blocking AI triage, and volunteer-coordination platform.

> **Scope Boundary:** Commensys coordinates community volunteers and neighborhood responders. It is **not** a substitute for official emergency services (`110`, `112`, `113`, `118`, `119`).

## 1. Execution Surfaces

```text
+-----------------------------------+      +------------------------------------+
|  Flutter Client (Android / macOS) |      |  Admin CAD Console (:1880 Loopback)|
|  - lib/ (Dart) + 5 Android .kt    |      |  - @commensys/admin-cli (tools/)   |
|  - App + Pinched Home Widget      |      |  - Pure ES Modules JS (web/src/)   |
|  - Optional dev Wasm preview :8080|      |  - AES-256-GCM vault + Ed25519     |
+-----------------+-----------------+      +------------------+-----------------+
                  | REST + WebSocket                          | Loopback proxy
                  +---------------------+---------------------+
                                        v
+-------------------------------------------------------------------------------+
|                     FastAPI Backend Core (backend/app/, :8000)                |
|  Auth/JWT/OTP · Incident Workflow · Non-Blocking Laya AI · DBSCAN · WS Fanout |
+-------------------+---------------------------+---------------+---------------+
                    |                           |               |
        +-----------v-----------+   +-----------v-------+   +---v---------------+
        | PostgreSQL 16+PostGIS |   | Redis 7 / Upstash |   | OSRM MLD (3-mode) |
        | Migrations 000..012   |   | 3-Tier + Pub/Sub  |   | :5000/:5001/:5002 |
        | SQLite fallback (dev) |   | Bounded RAM L3    |   | + Laya AI Triage  |
        +-----------------------+   +-------------------+   +-------------------+
```

## 2. Backend Core (`backend/app/`)

- **Transport & Composition:** `backend/app/main.py` wires lifespan hooks, security/rate-limit middleware, and modular routers across `routers/accounts/`, `routers/incidents/`, and `routers/ops/`.
- **3-Tier State & Persistence (`persistence/`, `cache/`):**
  - **Tier 1:** PostgreSQL 16 + PostGIS (`STATE_BACKEND=postgres`, ordered migrations `000`–`011` + `v2/012` tracked in `public.schema_migrations`, `ST_DWithin` spatial queries, optimistic version locking `incidents.version`, and append-only `public.audit_log`), with WAL SQLite for local dev/tests.
  - **Tier 2/3:** Redis (`redis://`/`rediss://` RESP or Upstash REST `/pipeline`) with `< 0.4s` automatic degradation to bounded `MemoryRedisFallback`, `CanonicalFallbackStore`, `SessionMicroCache`, and Lua atomic OTP/JIT/rate-limit scripts.
- **Non-Blocking AI Triage & DBSCAN (`triage/`, `workflow/`):** Incident intake returns `HTTP 201` immediately (`< 15 ms`), decoupling background bilingual Laya AI inference (`/v1/systemone`, 3-tier semantic cache, anti-poison pending sweeper) and spatio-temporal DBSCAN clustering (`150 m`, `30 min`, `min_samples=2`, reversible `/split`).
- **Geospatial Routing & Broadcast (`routing/`, `realtime/`):** `5 km` radius-scoped dispatch (`BROADCAST_RADIUS_M=5000`), exact coordinate stripping on unaccepted WebSocket frames, Indonesian address resolver (`routing/geocoder/`), and multi-profile OSRM MLD routing (`driving` `:5000`, `motorcycle` `:5001`, `foot` `:5002`) with optional TomTom traffic fusion and Redis L2 route cache.
- **Media Storage (`media/`):** Byte-range streaming (`206`), server-side video faststart/trimming when `ffmpeg` is present, zero-`boto3` AWS SigV4 Cloudflare R2 adapter (code-ready; defaults to `local_db` until external R2 cutover), and `168h` terminal retention GC.

## 3. Known Architectural Trade-Offs & Evolution

- **In-Process State Mirror (`--workers 1` Baseline):** `backend/app/main.py` (`_store`) and `backend/app/auth/service.py` (`_users_by_id`) maintain warm in-memory mirrors backed by optimistic version checks, point lookups, and incremental delta sync (`v2/012`). Full horizontal multi-worker deployment (`--workers >= 2`) requires live Redis Pub/Sub and progressive migration of remaining module-level singletons to FastAPI `app.state` dependency injection.
- **Flutter Web Wasm Preview vs. Native Targets:** Production citizen clients target native Android APK (+ 5 Kotlin files in `android/app/src/main/kotlin/` for home-screen widget & audio channel) and macOS apps. The Flutter Web Skwasm build (`:8080`) is a development preview; because CanvasKit/Skwasm renders on `<canvas>`, Lighthouse reports `NO_LCP` and requires manual semantic-tree activation for web screen readers.
- **External Production Integrations:** Cloudflare R2/WAF/Tunnel, Resend Email OTP, and live remote Laya AI inference are implemented and offline-tested in `main`, awaiting final staging/production domain cutover (`commensys.my.id`).
