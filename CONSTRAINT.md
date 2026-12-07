# COMMENSYS ARCHITECTURAL, ENGINEERING, & DATA CONSTRAINTS (`CONSTRAINT.md`)

Dokumen ini mendefinisikan batasan arsitektur mutlak (*non-negotiable constraints*), pemisahan permukaan (*pure surface separation*), distribusi **macOS & Android**, paket Node **Admin Web CLI**, persistensi **PostgreSQL 16 + PostGIS**, pipeline data cloud & injeksi uji coba kolaboratif, standar modularitas kohesif, kebersihan rahasia `.env`, dan protokol verifikasi anti-regresi untuk seluruh proyek **Commensys**.

> **Fundamental Doctrine:** ONE-SHOT COMPLETION · COHESIVE MODULARITY (`<= 350 LOC` ceiling, zero line-cramming, `ruff` + `mypy` + `C901 <= 20`, `<= 20` direct files/folder) · ZERO REGRESSION · PURE SURFACE SEPARATION · DISTRIBUTABLE ADMIN CLI (`@commensys/admin-cli`) · ZERO STATIC `.html` ROUTES · CENTRALIZED `.pycache/` · `.env`-ONLY SECRETS · REPRODUCIBLE DOCKER + LOCKFILE · CLOUD PERSISTENCE PIPELINE (ZERO SHORTCUT/MOCK/SHALLOW SURFACE) · ANTISLOP + CHROME MODERN WEB GUIDANCE (`DESIGN.md`) · REAL NON-BLOCKING LAYA AI.

---

## 0. Peta Dokumentasi Aktif & Disiplin Status (`[LIVE]` vs `[PENDING]`)

Seluruh referensi arsitektur aktif berpusat pada set ramping berikut:
- **Akar Publik:** [`README.md`](README.md), [`ARCHITECTURE.md`](ARCHITECTURE.md), [`SECURITY.md`](SECURITY.md), [`PRIVACY.md`](PRIVACY.md) *(tanpa lisensi MIT sesuai keputusan pemilik proyek)*.
- **Tata Kelola & Operasional:** [`AGENTS.md`](AGENTS.md), **`CONSTRAINT.md`** (dokumen ini), [`DESIGN.md`](DESIGN.md) (protokol UI/UX `antislop` + `modern-web-guidance`, kontrak MVC anti-regresi, sistem desain, & Pinched-Pipe Widget), [`DEPLOY_FLOW.md`](DEPLOY_FLOW.md) (alur deployment backend-only ke server bare-metal/cloud, domain `commensys.my.id`, Resend/R2/Redis/PostGIS/Laya/OSRM).
- **Kontrak & Paket:** [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) (kontrak lintas-permukaan, non-112 charter, `scrypt$`/JIT, privasi koordinat `COARSE_DECIMALS=3`, DBSCAN `150m/30m`, vault AES-256-GCM, 19 tabel SQL `000`–`v2/012`, Redis keyspace & 9 invariant, protokol Laya `/v1/systemone` & media non-blocking, serta backlog aktif FASE 1–3), [`backend/README.md`](backend/README.md), [`tools/README.md`](tools/README.md), [`test/Test_Doc/README.md`](test/Test_Doc/README.md), [`A_B_Testing/README.md`](A_B_Testing/README.md), [`.pycache/README.md`](.pycache/README.md).
- Item berlabel **`[LIVE]`** sudah berjalan di kode; item berlabel **`[PENDING]`** tetap mengikat sebagai aturan rancangan saat dieksekusi kelak.

---

## 1. Kemurnian Arsitektur Permukaan & Topologi Distribusi

Commensys adalah platform koordinasi komunitas (**bukan** pengganti layanan darurat resmi `110`/`112`/`113`/`118`/`119` / SPGDT) dengan pemisahan ketat antara aplikasi klien, konsol admin terdistribusi, dan inti API/WebSocket:

```text
+----------------------------------------------------------------------------------+
|                       COMMENSYS DECENTRALIZED SURFACES                           |
+-----------------------------------------+----------------------------------------+
|  KLIEN FLUTTER REPORTER & RELAWAN       |  ADMIN WEB CONSOLE (@commensys/admin-cli) |
|  Standalone Apps: macOS & Android       |  Distributable Node CLI Package        |
|  Stack: Pure Dart (Flutter App Only)    |  Stack: Pure JS (ES Modules) + DOM API |
|  Dev Preview Optional: :8080            |  Default Port: :1880 (--backend <url>) |
|  Surface: App + Top-Left Pinched Widget |  Access: Loopback + Auth/JIT Vault     |
+--------------------+--------------------+--------------------+-------------------+
                     |                                         |
                     | REST API (HTTP) & WebSocket             | Proxy /api/* & /ws/*
                     v                                         v
+----------------------------------------------------------------------------------+
|                    FASTAPI BACKEND CORE (backend/app/main.py + routers/ :8000)   |
|        Auth/OTP · Incident Workflow · Laya Non-Blocking · DBSCAN · WS Hub        |
|        3-Tier State: PostgreSQL 16 PostGIS + Redis + MemoryRedisFallback         |
|        Resilience: Cross-Worker Pub/Sub · Pending Sweeper · Media TTL GC         |
+----------------------------------------------------------------------------------+
```

### A. Permukaan & Konvensi Penamaan
1. **Klien Pelapor & Relawan (`Commensys · Mobile & Desktop App`):**
   - Dibangun dengan **Dart murni** di `lib/` (`MapScreen`, `AlertsScreen`, `SosScreen`, `SettingsScreen`) dengan pemisahan struktur antara **Page HP Dummy** (`lib/screens/phone_dummy/`, `lib/shell/phone_dummy_route_host.dart`) dan **Real Kode Widget** (`lib/widgets/home_widget/`, `lib/services/notifications/`, host Android [`android/app/src/main/kotlin/com/commencys/app/widget/`](android/app/src/main/kotlin/com/commencys/app/widget/) & `AudioChannelHandler.kt`). Port legacy `:8081` & `/api/auth/widget-session` tetap terpurge; widget memakai autentikasi App utama & kotak notifikasi satu arah (`/api/notifications`, `/api/notifications/seen`, `/ws/alerts`).
   - Preview lokal lintas-OS tersedia lewat [`start_all_three_ports.bat`](start_all_three_ports.bat) (Windows) dan [`start_all_three_ports.sh`](start_all_three_ports.sh) (macOS/Linux) untuk `:8000` & `:8080`.
2. **Admin Web CAD Console (`Commensys · Incident Dispatch Console`, [`tools/package.json`](tools/package.json)):**
   - Dijalankan sebagai CLI Node murni (`node tools/commencys_admin_cli.mjs serve --backend <BACKEND_URL> --port 1880`), bind default strict ke `127.0.0.1`, mendukung vault **AES-256-GCM** (`flows_cred.json` AAD `commencys-nodered-cred-v1`), `scrypt$` hashing, dan single-use JIT token (`x-jit-token`).
   - **Dilarang memakai Flutter/Dart untuk Admin CAD.**
3. **Konvensi Penamaan Bersih & Bebas Gimik Chrome HP:** Dilarang memakai istilah teatrikal/dummy (`"Pusat Komando"`, `"Sentinel"`, kode layanan `"112"`, atau `"Node-RED Port"`) di kode produksi, DOM, maupun tes; permukaan Flutter dilarang merender gimik status bar / frame ponsel palsu (`Dynamic Island`, jam `09:41`, `5G`, bezel `392x844`, home bar).

---

## 2. Eliminasi Total HTML Statis & Rute `.html`

1. **Zero Static `.html` Files & Zero `.html` Routes:**
   - Dilarang menyimpan atau menyajikan berkas `.html` statis di `web/`, `backend/`, `lib/`, `tools/`, `.local/`, maupun `demo/`, dilarang meninggalkan bundle Vite usang `web/assets/index-*`, dan dilarang mendaftarkan rute `/*.html` pada [`health_router.py`](backend/app/routers/ops/health_router.py).
2. **Dynamic Entry & ES Modules:**
   - HTML shell hanya dihasilkan dinamis saat runtime oleh [`dynamic_shell.py`](backend/app/admin/dynamic_shell.py) (`/`, `/admin`) dan [`dynamic_entry.mjs`](tools/admin_cli/dynamic_entry.mjs), lalu UI Admin CAD dimount programmatis oleh modul JS di `web/src/cad/` & `web/src/core/`.

---

## 3. Modularitas Kohesif, Anti-Line-Cramming, Batas Folder, & Higienitas Impor

Diaudit otomatis oleh [`test_architecture_and_modularity.py`](test/Test_Backend_Core_Infra/backend/runtime_api/test_architecture_and_modularity.py) serta [`pyproject.toml`](pyproject.toml):

1. **Kohesi & Batas Ukuran Berkas (`<= 350 LOC` Hard Ceiling, Target `<= 250 LOC`):**
   - Setiap `.dart` di `lib/`, `.js`/`.mjs` fungsional di `web/` dan `tools/` (kecuali aset vendor `web/assets/` & `leaflet.js`), `backend/app/main.py`, dan modul Python di subpaket backend (`admin/`, `audit/`, `auth/`, `cache/`, `matching/`, `media/`, `moderation/`, `persistence/`, `presence/`, `realtime/`, `routers/`, `routing/`, `schema_models/`, `security_guard/`, `triage/`, `workflow/`) **WAJIB `<= 350 LOC`**.
   - **Larangan Keras *Line-Cramming*:** Dilarang memampatkan beberapa pernyataan dalam satu baris (`a; b` / `if x: return y` / `with lock: return ...`) demi mengakali batas baris. Seluruh berkas Python di `backend/app/` & `backend/scripts/` **WAJIB** lolos `ruff check` (termasuk McCabe complexity `C901 <= 20` dan aturan keamanan `S`), `ruff format --check`, dan `mypy --follow-imports=silent backend/app`.
   - [`backend/app/main.py`](backend/app/main.py) bertugas tipis sebagai wiring lifespan, middleware ingress, dan komposisi router via `RouterRuntime` (`backend/app/runtime/`).
   - **Disiplin State & Singleton:** Dilarang menambah *module-level mutable global singleton* baru pada `backend/app/`; fitur stateful baru diarahkan ke FastAPI `app.state` DI atau persistensi Postgres/Redis.
2. **Batas Kepadatan Folder (`<= 20` File Langsung per Folder):**
   - Tidak ada direktori di `lib/`, `backend/`, `web/`, `test/`, atau `DocsArchive/` yang boleh melebihi **20 berkas langsung**; pecah berdasarkan kohesi domain, bukan mikro-fragmentasi buatan.
3. **Impor Python Kanonik & Kelengkapan Privasi/Keamanan:** Seluruh impor internal **WAJIB** berawalan `backend.app.*`. Repositori wajib mempertahankan [`SECURITY.md`](SECURITY.md), [`PRIVACY.md`](PRIVACY.md), dan [`ARCHITECTURE.md`](ARCHITECTURE.md) (tanpa lisensi open-source MIT), serta `5` berkas Kotlin di `android/app/src/main/kotlin/` beserta unit test JVM-nya.

---

## 4. Pipeline `.pycache/` Terpadu

1. Zero folder `__pycache__` tersebar di `backend/`, `test/`, `DocsArchive/`, `lib/`, `tools/`, `web/`, dan zero `.pytest_cache` di root repo.
2. Seluruh cache bytecode, pytest, dan compileall diarahkan ke `.pycache/` via [`pytest.ini`](pytest.ini), [`backend/pycache_pipeline.py`](backend/pycache_pipeline.py), dan [`backend/scripts/clean_pycache.py`](backend/scripts/clean_pycache.py).

---

## 5. Keamanan Rahasia `.env`, Auth Email OTP, & Multi-Admin Sync

1. **Blind `.env` & Zero Secret Leak:** Dilarang keras membaca isi mentah `.env` atau mencetak secret, credential URI Postgres/Redis/R2/Resend, PII mahasiswa/akun uji lama, maupun path mesin lokal ke chat, kode, log, atau MD. Kontrak env hanya didefinisikan di [`backend/app/config.py`](backend/app/config.py) (`.env.example` dan `render.yaml` sudah di-*purge*).
2. **Email OTP Minimal & Pengusiran Stack Lama:**
   - Auth internal memakai JWT HS256 + `scrypt$` + Email OTP (`EMAIL_AUTH_ENABLED`, `RESEND_API_KEY`, `EMAIL_FROM`, `OTP_TTL_SECONDS`, `OTP_DEV_HINT_ENABLED`, `AUTH_LOGIN_EMAIL_OTP`). Keycloak, Mailpit, `smtplib`, dan `flutter_appauth` telah dieliminasi.
3. **Multi-Admin Dinamis, Dummy Gate, & Guard Penghapusan:**
   - Mendukung multi-admin `usr_adm_*`, penjagaan *last-admin invariant* pada penghapusan akun (`DELETE /api/auth/me` -> `400` bila admin terakhir), `public.system_config` optimistic locking (`expected_version` -> `409`), sinkronisasi WS ke Admin Console, serta endpoint dummy ([`dummy_users_router.py`](dummy/backend/app/routers/accounts/dummy_users_router.py)) otomatis diblokir `403` saat `is_production_env` aktif.

---

## 6. Arsitektur Data 3-Tier & Ketahanan Operasional

1. **Tier 1 — PostgreSQL 16 + PostGIS (`STATE_BACKEND=postgres`):**
   - SSL wajib untuk cloud (`POSTGRES_SSLMODE=require`), peran terpisah (`commencys_app`, `commencys_readonly`, `commencys_migrator`), dengan hak *append-only* pada `public.audit_log` (`SELECT, INSERT` tanpa `UPDATE/DELETE/TRUNCATE`).
   - Normalisasi URL & pool limit terpusat di [`db.py`](backend/app/persistence/db.py) via `DB_POOL_MAX` & `DB_POOL_TIMEOUT_S`.
   - Migrasi berurut di [`backend/migrations/`](backend/migrations/): `000_init_roles.sql` s.d. `011_reported_accounts_dispatch_and_archive.sql` dan `v2/012_optimistic_version_and_delta_sync.sql` (dilacak pada `public.schema_migrations`, mendukung `--use-neon-api` via `NEON_API_KEY` serta teruji nyata terhadap container `postgis/postgis:16-3.5` di [`.github/workflows/ci.yml`](.github/workflows/ci.yml)).
2. **Tier 2 & Tier 3 — Resilient Redis Proxy + Bounded Fallback ([`backend/app/cache/`](backend/app/cache/)):**
   - Redis (`redis://`/`rediss://` TLS & Upstash HTTPS REST `/pipeline`) melakukan auto-degrade (`< 0.4s`) ke bounded `MemoryRedisFallback` (`MAX_MEM_KEYS = 10_000`), dipadukan dengan `CanonicalFallbackStore`, `SessionMicroCache` (`SESSION_MEM_TTL_S = 2.5s`, `MAX_SESSION_MEM_CACHE = 25_000`), skrip Lua atomik (`INCR_WITH_TTL_LUA`, `CONSUME_IF_MATCH_LUA`), dan *0ms footprint purge* (`purge_user_redis_footprint`). Rincian keyspace dan 9 Invariant berada di [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md).
3. **Ketahanan Multi-Worker, Sweeper Anti-Poison, & Media GC:**
   - **SOS Multi-Worker & Pub/Sub ([`intake_ops.py`](backend/app/routers/incidents/intake_ops.py), [`ws_alerts.py`](backend/app/realtime/ws_alerts.py), [`redis_fanout.py`](backend/app/realtime/redis_fanout.py)):** Promosi broadcast SOS mengecek keberadaan klaster subscriber lintas worker (`can_reach_cluster_subscribers`), serta memancarkan WS (`commencys:ws:alerts`) & invalidasi state (`commencys:state:sync`) anti-echo.
   - **Sweeper Anti-Starvation ([`pending_sweeper.py`](backend/app/workflow/pending_sweeper.py)):** `drain_pending_triage_cycle` mengeksekusi batch berurutan berbasis `(fails, -created, id)` dengan *exponential backoff* (`30s..600s`) agar tiket gagal tidak menahan tiket baru.
   - **Media Observability & Retention GC ([`media/storage.py`](backend/app/media/storage.py), [`retention.py`](backend/app/media/retention.py)):** Error `media_blobs` dicatat pada telemetri `/health/dependencies`, sementara GC TTL (`MEDIA_RETENTION_HOURS=168`) membersihkan media milik tiket terminal (`resolved`/`cancelled`).
4. **Isolasi Tes Otomatis (`test/conftest.py`) & Reproduksibilitas Container:** Test lokal memakai SQLite temporer + `MemoryRedisFallback` (`COMMENCYS_FORCE_MEMORY_REDIS=1`, `EMAIL_AUTH_ENABLED=0`); jalur Postgres/PostGIS nyata tervalidasi di CI atas service `postgis/postgis:16-3.5`. Build container wajib deterministik via [`Dockerfile`](Dockerfile) + lockfile [`backend/requirements.lock`](backend/requirements.lock), dan [`compose.yaml`](compose.yaml) wajib lintas-OS (tanpa path drive lokal seperti `D:/...`), menjalankan seluruh migrasi lewat service `migrate` (`apply_migrations.py`), serta meneruskan 3 URL OSRM (`:5000–:5002`).

---

## 7. Pipeline AI Non-Blocking (Laya), Media Enrichment, & DBSCAN

1. **Non-Blocking Laya + Loading Buffer:** Triase [`backend/app/triage/`](backend/app/triage/) memakai `POST /v1/systemone` & `/v1/systemone/batch` dwibahasa secara asinkron setelah tanda terima `201` (`< 15 ms`), tidak pernah memblokir klaim relawan atau menimpa `category` pelapor. Detail empiris dan kalibrasi berada di [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md).
2. **Multimodal Context & DBSCAN (`150m`, `30m`, `min_samples=2`):** `media_enrichment.py` menyuplai konteks suara/foto ke Laya; `clustering.py` dan `cluster_linker.py` tetap menautkan klaster spasio-temporal walaupun inferensi Laya gagal, dengan dukungan pemisahan persisten `POST /api/incidents/{id}/split` (`cluster_split_locked`).
3. **`backend/evaluation` telah dipurge permanen.**

---

## 8. Standar Web, Lintas-Platform, Anti-Slop, & Status Mandat Fase 1–3

1. **Web Security & Semantik:** HTML5 semantik bersih, CSP ketat (`script-src 'self'`, `X-Frame-Options: DENY`, `nosniff`), anti-XSS/CSRF/SSRF, dan zero efek glass/glow berat (palet dasar [`tokens.json`](tokens.json) / [`app_tokens.dart`](lib/theme/app_tokens.dart) diatur via [`DESIGN.md`](DESIGN.md)).
2. **Batasan AI Anti-Slop (`miqdadbadjuber/anti-slop` — Gitignored Lokal):**
   - **Higiene Kode (`antislop-code`):** Dilarang menulis banner pemisah dekoratif (`// ===`, `# ---`), emoji pada komentar/heading, komentar yang mengulang kode, atau narasi proses bertumpuk. Tetap jaga batas kohesi (`<= 350 LOC`), format `ruff`, & docstring/komentar *mengapa*.
   - **Filter UI/UX & Aksesibilitas:** Wajib memenuhi kontras WCAG AA (`>= 4.5:1` teks normal, `>= 3.0:1` teks besar `18px+` & komponen non-teks), target sentuh `>= 44 px`, aksesibilitas keyboard (`Tab`/`Enter`/`Escape` + fokus jelas), 3+ state data nyata, tata letak adaptif tanpa *overflow*, nol em dash (`—`) pada teks UI, nol statistik/testimoni palsu, pembatasan glassmorphism (`<= 1–2` elemen) & glow, serta verifikasi Delivery Gate `PASS/FAIL` pada [`DESIGN.md`](DESIGN.md). Admin CAD CLI (`tools/`, `web/src/cad/`, `:1880`) **dikecualikan** dari overhaul UI/UX klien.
3. **Kompatibilitas OS (`macOS`, `Android`, `Windows`):** Guard `!kIsWeb && defaultTargetPlatform == TargetPlatform.android` + `try / on MissingPluginException` pada setiap `MethodChannel` (`audio`, `location`, `phone`), gunakan `pathlib.Path`/`node:path`.
4. **Ringkasan Status Mandat (`FASE 1` – `FASE 3`):**
   - **`[LIVE]`:** Broadcast Spatial Radius `5 km` (`broadcaster.py`, `volunteer_queue.py`, `redis_fanout.py`, `PresenceService.find_nearby_users`), PostGIS (`003`..`v2/012`, `spatial_queries.py`), Geocoder Indonesia (`backend/app/routing/geocoder/`), dan 3-profil OSRM MLD lokal (`:5000–:5002` + TomTom + Redis L2 cache).
   - **`[CODE LIVE · EXT INFRA PENDING]`:** Adapter Cloudflare R2 (`r2_adapter.py`/`retention.py`) & Resend Email OTP (`email_mailer.py`) sudah live & teruji luring, menunggu cutover kredensial domain (`DEPLOY_FLOW.md`).
   - **`[PENDING]` / `[DEFERRED]`:** Rincian backlog ringan (filter duplikat UI mobile, WS `queue.refresh` mobile, knob `broadcast_radius_m` di CAD, serta reaktivitas CLI `:1880` opsional) terdokumentasi di [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md).

---

## 9. Pipeline Data Cloud & Injeksi Data Uji Kolaboratif (*Zero Shortcut / Mock / Shallow Surface*)

1. **Pemisahan Tegas Lingkungan:**
   - **Unit/CI Tests Luring (`pytest -q`, `flutter test`, `node --test`):** Tetap 100% terisolasi ke `SQLiteStateStore` temporer + `MemoryRedisFallback` (`test/conftest.py`, `EMAIL_AUTH_ENABLED=0`).
   - **Pengembangan & Data Uji Lintas-Laptop:** Segala injeksi dan data uji kolaboratif **WAJIB** masuk ke pipeline Cloud Persistence (`STATE_BACKEND=postgres` -> PostgreSQL 16 + PostGIS `000`–`v2/012`, Redis Pub/Sub, serta R2 / `public.media_blobs` via `save_media_bytes`). SQLite lokal (`.local/commencys-state.sqlite3`) tidak pernah sinkron otomatis antar-laptop.
   - **Server Produksi (`APP_ENV=production`):** Steril dari akun/tiket dummy; jalankan [`purge_demo_data.py`](dummy/backend/scripts/purge_demo_data.py) pra-go-live.
2. **Tiga Kontaminasi Terlarang (*Zero Tolerance*):**
   - **Larangan Jalur Shortcut:** Dilarang memutasi dict RAM (`_store`, `_users_by_id`, `_users`) tanpa transaksi `PostgresStateStore`; dilarang menjalankan SQL ad-hoc yang melompati PostGIS `geom`, `version`/`updated_at` (`v2/012`), `audit_log`, atau `sos_idempotency`; dilarang menyisipkan `if` khusus data uji (`is_demo_seed`, `usr_seed_*` bypass) di kode runtime `backend/app/`, `lib/`, maupun `web/src/`; dilarang men-commit `.local/*.sqlite3`, media lokal, atau `.env`.
   - **Larangan Jalur Mock Up:** Zero hardcoded data fiktif atau `MockApiClient` untuk verifikasi lintas-perangkat pada `lib/`, `android/`, dan `web/src/`.
   - **Larangan Jalur Shallow Surface:** Klien dilarang melakukan mutasi optimistik seolah berhasil saat backend membalas `403`/`409`/`422`/`503`; data uji wajib utuh relasional (`public.users` + `user_surveys` + `incidents` + `assignment_offers` + `media_blobs`/`R2` via `save_media_bytes`).
3. **Jalur Injeksi Sah (`Rule D1–D4`):**
   - Pastikan migrasi `000`–`v2/012` sinkron di DB Cloud (`apply_migrations.py --dsn <DSN>`).
   - **Prioritas 1:** Lewat endpoint API nyata (`POST /api/auth/register`, `/api/sos` + `Idempotency-Key`, `/api/incidents`, `/api/media/upload`, dsb.).
   - **Prioritas 2:** Lewat skrip CLI eksplisit di [`dummy/backend/scripts/seeds/`](dummy/backend/scripts/seeds/) atau endpoint non-prod [`dummy_users_router.py`](dummy/backend/app/routers/accounts/dummy_users_router.py) yang memprioritaskan `PostgresStateStore`, menolak `APP_ENV=production`, memanggil `invalidate_hot_caches()`, menandai `is_dummy=True` hanya untuk pembersihan [`purge_demo_data.py`](dummy/backend/scripts/purge_demo_data.py), dan membaca kredensial hanya dari env/CLI (`COMMENCYS_DEV_SEED_PASSWORD`).

---

## 10. Gerbang Verifikasi Wajib & Invarian HTTP

Seluruh gerbang wajib **100% hijau** setelah edit terakhir:

```powershell
.\.venv\Scripts\python.exe -B backend\scripts\clean_pycache.py
uvx ruff check backend/app backend/scripts
uvx ruff format --check backend/app backend/scripts
uvx mypy --follow-imports=silent backend/app
uvx bandit -r backend/app backend/scripts -ll -q
docker compose config -q
.\.venv\Scripts\python.exe -m pytest -q
$files = Get-ChildItem -Recurse -Filter *.test.mjs test | Where-Object { $_.FullName -notmatch '\\node_modules\\' } | ForEach-Object { $_.FullName }; node --test $files
flutter analyze --no-pub
flutter test --no-pub --timeout 25s
# E2E Browser (wajib saat menyentuh lib/, web/, tools/, atau router):
npx --prefix test/Test_E2E_Browser playwright test -c test/Test_E2E_Browser/playwright.config.mjs
```

**Invarian Status HTTP:** `400` (validasi/last-admin guard), `401`/`403` (auth/role/dummy prod gate), `404` (resource tidak ada), `409` (rebut klaim, stale `expected_version`, pre-accept `/api/eta`, active-broadcast conflict), `422` (Pydantic/header media), `503` (kegagalan store/database/eksternal eksplisit).
