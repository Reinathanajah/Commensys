# Commensys Automated Testing, Load Suite, & Quality Gate (`test/`)

Panduan resmi pengujian terotomasi, *load/concurrency suite*, dan *quality gate* **Commensys** lintas lapisan: FastAPI Core + PostGIS + Redis 3-Tier, Node Admin CLI (`:1880`) + CAD Web JS, Android Kotlin JVM, serta klien Flutter (`lib/`).

> **Referensi Arsitektur & Kontrak:** Lihat [`AGENTS.md`](../../AGENTS.md), [`CONSTRAINT.md`](../../CONSTRAINT.md), dan [`DocsArchive/INTEGRATION_CONTRACTS.md`](../../DocsArchive/INTEGRATION_CONTRACTS.md).

---

## 1. Isolasi Pengujian & Lingkungan Eksekusi

1. **Isolasi Lokal Wajib ([`test/conftest.py`](../conftest.py)):**
   - Fixture `isolated_state(autouse=True)` mengunci setiap tes `pytest` lokal ke **SQLite temporer** (`tmp_path`), `MemoryRedisFallback` (`COMMENCYS_FORCE_MEMORY_REDIS=1`), dan `EMAIL_AUTH_ENABLED=0` sehingga tidak pernah mencemari database atau layanan produksi.
2. **Validasi Nyata PostgreSQL + PostGIS di CI ([`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)):**
   - Pipeline CI menjalankan container service `postgis/postgis:16-3.5`, mengeksekusi [`backend/scripts/apply_migrations.py`](../../backend/scripts/apply_migrations.py) (`000_init_roles.sql` s.d. `011_reported_accounts_dispatch_and_archive.sql` + `v2/012_optimistic_version_and_delta_sync.sql`), serta memvalidasi query `ST_DWithin` dan jalur Postgres/PostGIS nyata bersama suite `pytest` (`--cov-fail-under=80`).
3. **Zero Network Mock Discipline:**
   - Seluruh uji Laya (`/v1/systemone` & `/batch`), Cloudflare R2 SigV4, Resend OTP, dan OSRM di lingkungan uji memakai server/transport mock terisolasi (`MockTransport` / test server lokal) yang memvalidasi kontrak skema asli.

---

## 2. Cakupan Suite per Ekosistem (`test/Test_*/`)

| Domain & Ekosistem | Lokasi Suite | Perintah Verifikasi | Cakupan Verifikasi Utama |
|---|---|---|---|
| **Backend FastAPI, Typing, SAST, & Modularitas** | `test/Test_*/backend/` | `uvx ruff check backend/app backend/scripts` · `uvx ruff format --check backend/app backend/scripts` · `uvx mypy --follow-imports=silent backend/app` · `uvx bandit -r backend/app backend/scripts -ll -q` · `.\.venv\Scripts\python.exe -m pytest -q` | Auth/`scrypt$`/OTP/JIT, SOS idempotency, multi-worker SOS broadcast (`ws_alerts.py`), `5 km` spatial radius (`broadcaster.py`), sweeper anti-poison (`pending_sweeper.py`), Laya `/v1/systemone`, DBSCAN (`150m`/`30m`), Cloudflare R2 SigV4 + GC `168h`, Redis 3-tier + Pub/Sub, OWASP adversarial, resilience drain, zero static/route `.html`, & audit modularitas (`<= 350 LOC`, `<= 20` file/dir, zero line-cramming) |
| **Admin CLI (`:1880`), Vault AES-256-GCM, & CAD Web JS** | `test/Test_Admin/web/`, `test/Test_AI_Triage/web/`, `test/Test_Backend_Core_Infra/web/` | `$files = Get-ChildItem -Recurse -Filter *.test.mjs test \| Where-Object { $_.FullName -notmatch '\\node_modules\\' } \| ForEach-Object { $_.FullName }; node --test $files` | Vault `scrypt` + AES-256-GCM (`flows_cred.json`), Ed25519 attestation, host/Origin/CSP guards, CLI bundler SHA-256, dynamic DOM mounting, & Laya CAD flow |
| **Flutter Mobile & Desktop (Dart)** | `test/Test_*/flutter/` | `flutter analyze --no-pub` & `flutter test --no-pub --timeout 25s` | Shell Pelapor, Map OSM, Alerts/Relawan App, permission gate kamera/mikrofon, receipt audio/offline queue, Pinched-Pipe Home Widget & Phone Dummy |
| **Android Kotlin JVM** | `android/app/src/test/` | `./gradlew :app:testDebugUnitTest --no-daemon` | `CommensysHomeWidgetBridge`, `AudioChannelHandler`, `MainActivity` helpers |
| **Browser E2E & Lighthouse** | `test/Test_E2E_Browser/` | `npx --prefix test/Test_E2E_Browser playwright test -c test/Test_E2E_Browser/playwright.config.mjs` | Flutter Web Wasm (`:8080`), Pinched Widget, Admin CAD CLI (`:1880`), WS live sync, & Lighthouse accessibility/CLS/Best Practices budgets |

---

## 3. Load, Concurrency & Soak Suite (`test/Test_Load/`)

Menjalankan uji konkurensi asinkron (`L2`–`L4` via `pytest`) dan profil beban penuh (`L1`–`L5` via `Grafana k6`) hanya pada stack lokal/CI terisolasi.

- **Safety Guard Anti-Produksi:** Seluruh harness menolak eksekusi otomatis jika mendeteksi target non-loopback (`commensys.my.id`, DSN cloud, Upstash Redis produksi, atau Resend live).
- **Skenario:**
  - **L1 (`k6`):** Read & poll baseline (`GET /api/incidents` + `ETag 304`, `/api/notifications`, `/api/presence/users`, `/health`) hingga 120 VU.
  - **L2 (`pytest` & `k6`):** 50x SOS paralel 1 `Idempotency-Key` (1 `201` + 49 `200`), 20x accept race (batas `MAX_EVENT_PARTICIPANTS=10` + mutual-exclusion per relawan).
  - **L3 (`pytest` & `k6`):** 20x login `scrypt` paralel + JSON besar `> 64 KB` vs latensi `/health` non-blocking.
  - **L4 (`pytest` & `k6/ws`):** 150 subscriber `/ws/alerts` dengan radius `5 km`, 0 kebocoran koordinat eksak, & cleanup 100% socket gagal.
  - **L5 (`k6` soak):** 25 VU campuran konstan (`LOAD_PROFILE=soak`) untuk stabilitas RSS dan pool koneksi.

---

## 4. Artefak SQA Workbook (`test/Test_Doc/`)

Deliverables workbook SQA berbasis standar IEEE 829 berada langsung di direktori ini ([`Full_System_SQA/SQA_Full_System_Commensys.xlsx`](Full_System_SQA/SQA_Full_System_Commensys.xlsx), [`Frontend_SQA/SQA_Frontend_Commencys.xlsx`](Frontend_SQA/SQA_Frontend_Commencys.xlsx), dan [`Backend_SQA/SQA_Backend_Commencys.xlsx`](Backend_SQA/SQA_Backend_Commencys.xlsx)). Kebenaran status teknis harian selalu mengikuti eksekusi langsung suite otomatis di atas dan [`test_architecture_and_modularity.py`](../Test_Backend_Core_Infra/backend/runtime_api/test_architecture_and_modularity.py).
