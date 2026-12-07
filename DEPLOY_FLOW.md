# COMMENCYS — PLAYBOOK DEPLOYMENT & KURASI SERVER (`DEPLOY_FLOW.md`)

> **Ditujukan untuk:** AI Agent / Maintainer Server Ubuntu Bare-Metal (`vector-server`) & Pemilik Domain (`commensys.my.id`).  
> **Prinsip Utama:** **Backend-Only Server (`127.0.0.1:8000`) · Zero Sub-Path (`/commencys-api` dilarang) · Zero Flutter Web Hosting (`/commencys/` dilarang) · Admin CAD Loopback CLI (`:1880`) Only · Zero Hardcoded Secret.**  
> **Wajib Dibaca Sebelum Eksekusi:** [`AGENTS.md`](AGENTS.md), [`CONSTRAINT.md`](CONSTRAINT.md), dan [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md).

---

## 0. Ringkasan Eksekusi Agent Server (Aturan Mutlak)

Jika Anda (Agent / Engineer di Ubuntu Server) membaca dokumen ini untuk menyiapkan atau memperbaiki deployment Commensys di server:

1. **HANYA deploy Backend FastAPI + layer data/AI/routing (`127.0.0.1:8000`).**
   - **HAPUS/MATIKAN** proses `python -m http.server` atau web server statis apa pun untuk bundel web Flutter (`/commencys/`). Pelapor & relawan produksi menggunakan APK Android / App macOS / Native Kotlin Widget.
   - **JANGAN** meletakkan API di balik sub-path (`/commencys-api`). Sub-path merusak WebSocket [`AppConfig.wsUrlFor`](lib/services/app_config.dart#L96-L100) (`/ws/alerts` hilang prefix) dan merusak path aset root-relative. Berikan root subdomain **`https://api.commensys.my.id/`** (atau port root TLS khusus saat staging Tailscale).
   - **TUTUP TOTAL** Admin CAD Web, Swagger, & OpenAPI di publik (`APP_ENV=production`, `SERVE_PUBLIC_WEB=false`, `SERVE_DOCS_ON_PUBLIC=false`, `STRICT_ADMIN_AUTH=true`). Admin CAD dijalankan secara lokal di laptop operator via CLI [`tools/commencys_admin_cli.mjs`](tools/commencys_admin_cli.mjs) (`127.0.0.1:1880`).
2. **Jangan membaca/mencetak nilai `.env` ke log/stdout**, jangan menyimpan password role DB bawaan `'commencys-local-only'`, dan jangan mengaktifkan akun seed dummy pada server publik.

```mermaid
flowchart LR
    subgraph Devices["Perangkat Klien & Operator (Di Luar Server)"]
        APK["Flutter Android / macOS App\n(--dart-define=API_BASE=https://api.commensys.my.id)"]
        KW["Android Native Kotlin Widget\n(5 .kt files + sync sesi dari App)"]
        CLI["Admin CLI Loopback :1880\nnode tools/commencys_admin_cli.mjs serve --backend https://api.commensys.my.id"]
    end

    subgraph CF["Cloudflare Edge (commensys.my.id)"]
        WAF["WAF Block (/admin, /app.js, /src/cad/*, /docs, /redoc, /openapi.json, *.html)\n+ Cache Bypass (/api/*, /ws/*, /health*)"]
        TUN["cloudflared Tunnel (Outbound HTTPS)"]
    end

    subgraph Server["Server Ubuntu Bare-Metal (127.0.0.1)"]
        NGX["Opsional Nginx (config/nginx/commensys.conf)\nWS timeout 86400s · Range off-buffer"]
        API["systemd: commensys-api (:8000)\nuvicorn backend.app.main:app"]
        PG["PostgreSQL 16 + PostGIS\n(127.0.0.1:5432)"]
        RD["Redis 7 TCP\n(127.0.0.1:6379)"]
        LY["laya-serve v0.1.0\n(127.0.0.1:<port>)"]
        OS["osrm-routed MLD\n(127.0.0.1:5000–5002)"]
    end

    subgraph Ext["Layanan Eksternal (BELUM TERHUBUNG — Cutover Domain)"]
        R2["Cloudflare R2 Private Bucket [CODE LIVE · EXT PENDING]\n(SigV4 S3 + GC 168h)"]
        RES["Resend HTTPS API [CODE LIVE · EXT PENDING]\n(Verified Sender: no-reply@commensys.my.id)"]
    end

    APK -->|"HTTPS + WSS"| WAF
    KW -->|"HTTPS"| WAF
    CLI -->|"HTTPS + WSS"| WAF
    WAF --> TUN --> NGX --> API
    API --> PG
    API --> RD
    API --> LY
    API --> OS
    API -->|"AWS4-HMAC-SHA256"| R2
    API -->|"api.resend.com"| RES
```

---

## 1. Langkah Eksekusi Berurut di Server Ubuntu Bare-Metal

### Langkah 1 — Audit Proses Lama & Update Repo ke `main`

1. **Hentikan layanan usang & web statis:**
   - Hentikan `python -m http.server` (atau unit/tmux/nohup) yang menyajikan `/commencys/`.
   - Hapus proxy routing sub-path `/commencys/` dan `/commencys-api` dari config proxy (Tailscale Serve / Nginx / Caddy).
2. **Tarik kode `main` terbaru & sinkronkan environment Python:**
   ```bash
   cd /path/ke/Commensys
   git fetch origin main && git checkout main && git pull --ff-only
   .venv/bin/pip install --upgrade -r backend/requirements.txt
   .venv/bin/python -B backend/scripts/clean_pycache.py
   ```
   Pastikan folder `.pycache/bytecode` aktif (set `PYTHONPYCACHEPREFIX` agar tidak mengotori repo dengan `__pycache__`).

### Langkah 2 — Database PostgreSQL 16 + PostGIS (Fix `/health/database`)

**Diagnosis masalah sebelumnya:** `001_initial_schema.sql` menampakkan Postgres Ubuntu (`16.15/16.16`) sempat dihubungkan melalui gateway eksternal `:10000` dengan `tls: false`, sementara `/health/database` melapor `reachable: false` dan `/health/dependencies` fluktuatif karena perbedaan antara `state_store.ping()` (`SELECT 1`) vs `_DIAGNOSTIC_SQL` ([`db.py`](backend/app/persistence/db.py#L24-L29)) dan batas ketat `_PROBE_TIMEOUT_S = 1.2` ([`health_probes.py`](backend/app/persistence/health_probes.py#L23)).

1. **Pastikan API di Ubuntu tersambung langsung via loopback `127.0.0.1:5432`:**
   - Gunakan Postgres 16 + PostGIS lokal di mesin yang sama (`apt install postgresql-16-postgis-3` atau `docker compose --profile data up -d postgis`), **bukan** lewat gateway eksternal `:10000`.
   - Set `POSTGRES_HOST=127.0.0.1`, `POSTGRES_PORT=5432`, `POSTGRES_SSLMODE=prefer`, `DB_POOL_MAX=8`, `DB_POOL_TIMEOUT_S=10`.
   - *(Jika memakai Neon Cloud DB alih-alih Postgres lokal:* pakai `DATABASE_URL` endpoint `-pooler`, **WAJIB `POSTGRES_SSLMODE=require`** agar `tls: true`, `DB_POOL_MAX=4`, `DB_POOL_TIMEOUT_S=15`, `POSTGRES_CONNECT_TIMEOUT_S=10`; [`db.py`](backend/app/persistence/db.py) otomatis menghapus query param `channel_binding`/`connection_limit`).
2. **Jalankan migrasi [`000`–`011` + `v2/012`](backend/migrations/) secara idempoten:**
   ```bash
   # Jalankan memakai superuser / pemilik DB (scan rekursif v2/ otomatis):
   .venv/bin/python backend/scripts/apply_migrations.py --dsn "postgresql://<ADMIN_USER>:<ADMIN_PASS>@127.0.0.1:5432/commensys"
   ```
   *(Tambahkan `--skip-roles` hanya bila role `commencys_app` & `commensys_readonly` sudah dibuat sebelumnya di DB managed seperti Neon).*
3. **WAJIB — Ganti Password Role Bawaan `000_init_roles.sql`:**
   File [`000_init_roles.sql`](backend/migrations/000_init_roles.sql) membuat password default dev (`commencys-local-only` / `commencys-readonly-only`). **Segera** ubah di `psql` agar selaras dengan `POSTGRES_APP_PASSWORD` produksi:
   ```sql
   ALTER ROLE commencys_app WITH LOGIN PASSWORD '<STRONG_APP_PASSWORD>';
   ALTER ROLE commencys_readonly WITH LOGIN PASSWORD '<STRONG_RO_PASSWORD>';
   ```
4. **Bersihkan user sandbox lama bila database bekas staging:** hapus baris user uji (`usr_wahibjosh`, `usr_vol_ahmad`, dsb.) dari `public.users` jika tidak memakai akun seed di produksi.

### Langkah 3 — Redis Lokal & Aturan Worker Uvicorn

1. **Pasang Redis lokal (`redis-server` di `127.0.0.1:6379`)** dibanding mengandalkan kuota free tier Upstash agar polling, rate-limiter Lua, OTP, JWT revocation, & heartbeat tidak pernah kehabisan limit.
2. **Aturan Pub/Sub Multi-Worker ([`lifespan_worker.py`](backend/app/runtime/lifespan_worker.py#L51-L55)):**
   - `run_resp_pubsub_loop` **HANYA hidup bila `REDIS_URL` (`redis://` atau `rediss://`) terisi** dan `REDIS_PUBSUB_ENABLED=true`. (`UPSTASH_REDIS_REST_URL` HTTP tidak menjalankan Pub/Sub).
   - Untuk server RAM terbatas yang berbagi dengan Laya/OSRM, gunakan `uvicorn --workers 1` dengan `REDIS_URL=redis://127.0.0.1:6379/0`. Bila menambah worker (`--workers >= 2`), pastikan `REDIS_URL` menunjuk Redis yang sama.

### Langkah 4 — Laya AI (`laya-serve v0.1.0`) & OSRM Routing Lokal

1. **Laya AI (Satu Host — Loopback, Tanpa Hairpin HTTPS):**
   - Arahkan **`LAYA_BASE_URL=http://127.0.0.1:<PORT_LAYA>`** (jangan tembak `https://vector-server.tail53166f.ts.net`; membuang latensi ~40 ms TLS). `allow_private_hosts=True` sudah diizinkan pada [`health_probes.py`](backend/app/persistence/health_probes.py#L58).
   - Pastikan server `laya-serve` hanya memuat **1 checkpoint residen** (`mmBERT-base` ±1.5 GB RSS -> dua checkpoint berisiko OOM `502`, lihat [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md)).
   - Set `LAYA_WARMUP_ON_STARTUP=true`, `LAYA_CLASSIFY_PATH=/v1/systemone`, `LAYA_BATCH_PATH=/v1/systemone/batch`, `LAYA_TIMEOUT_S=12.0`, `LAYA_WARMUP_TIMEOUT_S=35.0`, `TRIAGE_SWEEP_INTERVAL_S=30.0`.
2. **OSRM MLD Lokal Multi-Profil (`:5000`, `:5001`, `:5002` — Sudah Implementasi di Repo):**
   - [`compose.yaml`](compose.yaml#L37-L107) sudah menyediakan 3 kontainer OSRM lokal pada profile `routing`: `osrm` (`:5000` driving/car), `osrm-motorcycle` (`:5001`), dan `osrm-foot` (`:5002`), otomatis diprobe oleh [`osrm_endpoints.py`](backend/app/routing/osrm_endpoints.py), dilengkapi cache L1/L2 Redis (`route_cache.py`) serta fusi trafik opsional **TomTom** (`TOMTOM_API_KEY`).
   - Jika RAM server terbatas (`<= 4 GB` total): kosongkan `OSRM_BASE_URL=""` untuk sementara agar rute memakai fallback jujur `straight_line_fallback` (`estimate_only=True`).

### Langkah 5 — Setup Lintas-Pihak dengan Pemilik Domain `commensys.my.id` (`[EXT INFRA PENDING]` — R2, Resend, Cloudflare Tunnel)

> [!IMPORTANT]
> **Status Saat Ini:** Kode adapter Resend & Cloudflare R2 serta skrip hardening WAF/Tunnel sudah **`[CODE LIVE]`** di `main`, **namun layanan eksternal Resend dan Cloudflare belum terhubung secara operasional (`[EXT INFRA PENDING]`)**. Agent di server juga **tidak bisa** membuat DNS record pada zona `commensys.my.id` tanpa keterlibatan pemilik domain Cloudflare. **Jangan meminta `CLOUDFLARE_API_TOKEN` admin global dari pemilik domain** — minta hanya token/kredensial spesifik minimal berikut saat cutover:

| Komponen | Yang Dilakukan Pemilik Domain `commensys.my.id` | Yang Dilakukan Agent/Admin Server Ubuntu |
|---|---|---|
| **Cloudflare Tunnel (`api.commensys.my.id`)** | Buat Cloudflare Tunnel -> pasang CNAME **`api.commensys.my.id -> <tunnel-uuid>.cfargotunnel.com`** (Proxied) -> jalankan [`configure_cloudflare.py`](backend/scripts/configure_cloudflare.py) untuk SSL Strict, WebSockets ON, Cache Bypass (`/api/*`, `/ws/*`, `/health*`), & WAF block CAD/docs/html -> kirim **Tunnel Token** ke server. | Jalankan `cloudflared` daemon menggunakan **Tunnel Token** memetakan **`api.commensys.my.id -> http://127.0.0.1:8000`** (atau lewat Nginx lokal [`config/nginx/commensys.conf`](config/nginx/commensys.conf) untuk `proxy_buffering off` pada `/api/media/` & WS `86400s`). **Wajib meneruskan method `OPTIONS` + header `Origin`/`Access-Control-Request-*`** langsung ke FastAPI (jangan pakai `BaseHTTPRequestHandler` Python tanpa `do_OPTIONS`, karena memicu `HTTP 501` pada CORS preflight dari frontend lokal). |
| **Resend Email OTP** | Verifikasi `commensys.my.id` di Resend Dashboard + pasang DNS `TXT`/`MX` SPF, DKIM (`resend._domainkey`), & DMARC (`DNS only` / awan abu-abu di Cloudflare) -> kirim **1 `RESEND_API_KEY` (Sending-only)** untuk domain tersebut. | Set di `.env`: `EMAIL_AUTH_ENABLED=true`, `RESEND_API_KEY=<kunci>`, `EMAIL_FROM="Commensys Security <no-reply@commensys.my.id>"`, dan **`OTP_DEV_HINT_ENABLED=false`**. *(Jangan gunakan `@commensys.local` di produksi).* |
| **Cloudflare R2** | Buat API Token R2 S3 dengan scope **Read/Write khusus 1 bucket** -> kirim `R2_API_ENDPOINT`, `R2_ACCOUNT_ID`, `R2_BUCKET_NAME`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`. Biarkan bucket **private**. | Set ke `.env` server; pantau kapasitas `.local/media` dan pastikan `MEDIA_RETENTION_HOURS=168` berjalan agar GC membersihkan tiket `resolved`/`cancelled`. Jangan membuka public bucket URL agar RBAC [`media_router.py`](backend/app/routers/ops/media_router.py) tetap berlaku. |

**Peringatan `CLOUDFLARE_ORIGIN_VERIFY_SECRET`:**
Fungsi [`verify_edge_origin`](backend/app/security_guard/client_resolver.py#L141-L148) menolak semua traffic dengan `HTTP 403 Direct origin access is forbidden` apabila `CLOUDFLARE_ORIGIN_VERIFY_SECRET` diisi namun request tidak membawa header `X-Origin-Verify`. **Biarkan kosong (`""`)** jika memakai Cloudflare Tunnel loopback tanpa Transform Rule Edge; isi hanya setelah Cloudflare Transform Rule (atau Nginx upstream) terbukti mengirim header `X-Origin-Verify` identik.

### Langkah 6 — Template `.env` Produksi & Service `systemd`

1. **Template `.env` Server (`/path/ke/Commensys/.env`, hak akses `chmod 600`):**
   *(Ganti seluruh `<...>` dengan nilai acak kuat. Kosongkan `SEED_REPORTER_*` & `SEED_VOLUNTEER_*` di server publik.)*

   ```env
   # --- Mode Produksi & Hardening Permukaan ---
   APP_ENV=production
   SERVE_PUBLIC_WEB=false
   SERVE_DOCS_ON_PUBLIC=false
   STRICT_ADMIN_AUTH=true
   STATE_BACKEND=postgres

   # --- Database PostgreSQL + PostGIS (Lokal Server Loopback) ---
   POSTGRES_HOST=127.0.0.1
   POSTGRES_PORT=5432
   POSTGRES_DB=commencys
   POSTGRES_APP_USER=commencys_app
   POSTGRES_APP_PASSWORD=<PASSWORD_COMMENCYS_APP_KUAT>
   POSTGRES_SSLMODE=prefer
   POSTGRES_CONNECT_TIMEOUT_S=5
   DB_POOL_MAX=8
   DB_POOL_TIMEOUT_S=10

   # --- Redis Lokal Server (Cache, Rate Limit, OTP, JWT Revocation, Pub/Sub) ---
   REDIS_URL=redis://127.0.0.1:6379/0
   REDIS_PUBSUB_ENABLED=true
   REDIS_COMMAND_TIMEOUT_S=0.4

   # --- Rahasia Auth, Admin Vault, & Bootstrap Admin ---
   AUTH_JWT_SECRET=<RANDOM_HEX_64_CHAR>
   AUTH_JWT_TTL_S=86400
   ADMIN_CREDENTIAL_SECRET=<RANDOM_HEX_64_CHAR>
   JIT_TTL_S=900
   SEED_ADMIN_DISPLAY_NAME=<ADMIN_DISPLAY_NAME_UNIK>
   SEED_ADMIN_PASSWORD=<PASSWORD_ADMIN_KUAT_NON_DEFAULT>
   # Pastikan seed reporter/volunteer kosong di server publik:
   SEED_REPORTER_USERNAME=
   SEED_REPORTER_PASSWORD=
   SEED_VOLUNTEER_USERNAME=
   SEED_VOLUNTEER_PASSWORD=

   # --- Edge CORS & Trusted Proxies ---
   TRUSTED_PROXIES=127.0.0.1,::1,localhost,100.64.0.0/10
   CORS_ORIGINS=https://api.commensys.my.id
   CLOUDFLARE_ORIGIN_VERIFY_SECRET=

   # --- Email OTP & Magic Link Reset (Resend Verified Domain commensys.my.id) ---
   EMAIL_AUTH_ENABLED=true
   RESEND_API_KEY=<RESEND_SENDING_KEY>
   EMAIL_FROM="Commensys Security <no-reply@commensys.my.id>"
   OTP_TTL_SECONDS=60
   OTP_DEV_HINT_ENABLED=false
   AUTH_LOGIN_EMAIL_OTP=false
   PUBLIC_WEB_ORIGIN=https://api.commensys.my.id

   # --- Cloudflare R2 Media Storage (Private Bucket) ---
   R2_API_ENDPOINT=https://<ACCOUNT_ID>.r2.cloudflarestorage.com
   R2_ACCOUNT_ID=<ACCOUNT_ID>
   R2_BUCKET_NAME=<BUCKET_NAME>
   R2_ACCESS_KEY_ID=<R2_KEY_ID>
   R2_SECRET_ACCESS_KEY=<R2_SECRET_KEY>
   MEDIA_RETENTION_HOURS=168

   # --- Laya AI & OSRM (Loopback Same-Host) ---
   LAYA_BASE_URL=http://127.0.0.1:<PORT_LAYA>
   LAYA_CLASSIFY_PATH=/v1/systemone
   LAYA_BATCH_PATH=/v1/systemone/batch
   LAYA_TIMEOUT_S=12.0
   LAYA_WARMUP_TIMEOUT_S=35.0
   LAYA_WARMUP_ON_STARTUP=true
   TRIAGE_SWEEP_INTERVAL_S=30.0
   OSRM_BASE_URL=http://127.0.0.1:5000
   OSRM_PROFILE=driving
   OSRM_TIMEOUT_S=4.0
   BROADCAST_RADIUS_M=5000.0
   ```

2. **Contoh Unit `systemd` (`/etc/systemd/system/commensys-api.service`):**
   ```ini
   [Unit]
   Description=Commensys FastAPI Core API & WebSocket
   After=network-online.target postgresql.service redis-server.service
   Wants=network-online.target

   [Service]
   Type=simple
   User=<SERVER_USER>
   WorkingDirectory=/path/ke/Commensys
   Environment=PYTHONPYCACHEPREFIX=/path/ke/Commensys/.pycache/bytecode
   EnvironmentFile=/path/ke/Commensys/.env
   ExecStart=/path/ke/Commensys/.venv/bin/python -m uvicorn backend.app.main:app --host 127.0.0.1 --port 8000 --workers 1
   Restart=always
   RestartSec=3

   [Install]
   WantedBy=multi-user.target
   ```

---

## 2. Alur Kerja Berkelanjutan (CI -> Server -> Mobile APK & CLI)

1. **Sinkronisasi Kode Server (`main` only):**
   - Semua PR wajib hijau di [`.github/workflows/ci.yml`](.github/workflows/ci.yml) (`pytest` termasuk Postgres/PostGIS nyata `000`–`011` + `v2/012`, `node --test`, `flutter analyze`, `flutter test`).
   - Di server Ubuntu, update dijalankan via `deploy.sh` (manual atau GitHub Actions SSH via Tailscale):
     ```bash
     git fetch origin main && git checkout main && git pull --ff-only
     .venv/bin/pip install -r backend/requirements.txt
     .venv/bin/python -B backend/scripts/clean_pycache.py
     .venv/bin/python backend/scripts/apply_migrations.py --dsn "$COMMENCYS_MIGRATE_URL"
     sudo systemctl restart commensys-api
     ```
2. **Aturan Kompatibilitas API & DB:**
   - Karena APK di HP penguji tidak ikut ter-update otomatis, perubahan skema API & SQL harus **aditif / backward-compatible** (`ADD COLUMN IF NOT EXISTS` dahulu, hapus field lama nanti).
3. **Menghubungkan Mobile App & Admin CLI ke Server:**
   - **Android APK / macOS App:**
     ```bash
     flutter build apk --release --dart-define=API_BASE=https://api.commensys.my.id
     ```
     Pengguna juga bisa menukar base URL langsung dari kartu **Server & Sinkronisasi** di halaman Setelan tanpa rebuild.
   - **Admin Web CAD (Dari Laptop Admin, Bukan Server):**
     ```bash
     node tools/commencys_admin_cli.mjs install --backend https://api.commensys.my.id --port 1880
     node tools/commencys_admin_cli.mjs serve --backend https://api.commensys.my.id --port 1880
     ```

---

## 3. Acceptance Checklist Pasca-Deploy & Celah Kode yang Perlu Ditambal Pra-Cutover

### A. Perintah Uji Verifikasi di Server (`curl` Acceptance Gates)

```bash
# 1. Lokal Origin (wajib lulus sebelum cek Edge):
curl -fsS http://127.0.0.1:8000/health
# Harapkan: {"status":"ok","service":"commencys-mvp"}

curl -fsS http://127.0.0.1:8000/health/database
# Harapkan: "ready":true, "storage_reachable":true, "database":{"reachable":true, "tls":false/true, ...}

curl -fsS http://127.0.0.1:8000/health/dependencies
# Pastikan postgis.reachable=true, redis.reachable=true, redis.mode="redis", laya.reachable=true (latency < 10ms loopback)

# 2. Publik Edge (https://api.commensys.my.id):
curl -s -o /dev/null -w "%{http_code}\n" https://api.commensys.my.id/docs          # Harapkan: 403 atau 404 (TIDAK BOLEH 200)
curl -s -o /dev/null -w "%{http_code}\n" https://api.commensys.my.id/openapi.json  # Harapkan: 403 atau 404 (TIDAK BOLEH 200)
curl -s -o /dev/null -w "%{http_code}\n" https://api.commensys.my.id/admin         # Harapkan: 403 (blokir publik)
curl -s -o /dev/null -w "%{http_code}\n" https://api.commensys.my.id/cad.html      # Harapkan: 403 atau 404
```

### B. Status Perbaikan Pra-Cutover Produksi

1. **Redaksi `"path"` & `"url"` di `health_probes.py`:** **`[SUDAH BERES DI MAIN]`** — [`_check_media_dir`](backend/app/persistence/health_probes.py#L84-L100) sudah tidak memaparkan direktori filesystem host, dan `_redact_upstream_urls` sudah men-*strip* field `"url"`.
2. **Argumen CLI [`configure_cloudflare.py`](backend/scripts/configure_cloudflare.py#L131):** **`[SUDAH BERES DI MAIN]`** — `--origin-target` sudah menjadi flag utama (`--render-host` hanya alias kompatibilitas).
3. **Mode ketat R2 (`[OPSIONAL PRA-CUTOVER]`):** apabila server produksi melarang fallback ke DB blob saat R2 gagal atau belum siap, ubah [`resolved_media_storage_backend`](backend/app/config.py#L97-L104) agar mewajibkan error `503` saat `MEDIA_STORAGE_BACKEND=r2` eksplisit.
4. *(Hanya bila suatu saat memakai staging sub-path sementara)*: sesuaikan [`AppConfig.wsUrlFor`](lib/services/app_config.dart#L96-L100) agar mempertahankan base path alih-alih mengganti ke root `/ws/alerts`.

---

## 4. Ringkasan Kurasi FASE 1 – FASE 3 (Panduan Prioritas Tim)

Detail lengkap telah disinkronkan pada [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md):

| Rencana & Item | Status | Keputusan Migrasi Server | Catatan Fakta Codebase `main` |
|---|---|---|---|
| **FASE 1 — A1, A2, B1, C** (Dedup queue backend, `enrich_runner` clustering, `403` dummy prod gate, purge Keycloak/Mailpit/SMTP, & migrasi `000`–`012`) | **`[LIVE]`** | **Selesai** | Sudah berjalan di kode. |
| **FASE 1 — B2 Resend Email Adapter** | **`[CODE LIVE · EXT PENDING]`** | **Tunda ke Cutover Domain** | Adapter HTTP Resend live di kode; **akun/domain Resend eksternal belum terhubung** (`EMAIL_AUTH_ENABLED=false` lokal). |
| **FASE 1 — A3** (`web/src/volunteer/*`, `:8081`) | **`[PURGED FROM REPO]`** | **Dihapus** | Direktori `web/src/volunteer/` sudah tiada; relawan memakai Flutter App + Android Native Widget. |
| **FASE 1 — A4–A6** (Flutter `deduplicatedInto` + filter UI mobile) | **`[PARTIAL · PENDING MOBILE]`** | **3 Gap Ringan di `lib/`** | `incident.dart` (`deduplicatedInto`) sudah live; tersisa filter UI `alerts_data_helper.dart`, `ws_sync_bridge.dart`, & opsional `clearCluster`. |
| **FASE 2A — 2A-1, 2A-3, 2A-4** (PostGIS `003`..`012`, Geocoder Indonesia, & Multi-Profil OSRM `:5000–:5002` + TomTom + L2 Cache) | **`[LIVE]`** | **Selesai** | Geocoder & 3-kontainer OSRM lokal sudah aktif (`ORS -> Valhalla` dihapus permanen). |
| **FASE 2A — 2A-2 Cloudflare R2 Adapter** (`r2_adapter.py`, `retention.py`) | **`[CODE LIVE · EXT PENDING]`** | **Tunda ke Cutover Domain** | SigV4/adapter/GC live & teruji luring; **Cloudflare R2 & Tunnel eksternal belum terhubung** (`local_db` aktif lokal). |
| **FASE 2B — Inti `5 km` Broadcast** & **3.2/3.3** | **`[LIVE]` / `[PARTIAL]`** | **Core Live · Sisa Mobile/Admin** | Backend REST/WS/PubSub & `presence.location` live; Web `3.1` terpurge; sisa Flutter `queue.refresh` & knob CAD `broadcast_radius_m`. |
| **FASE 3 — Keseluruhan** (`@preact/signals-core`, `@xstate/store`, keyed Leaflet pool) | **`[DEFERRED CLI-ONLY]`** | **Opsional CLI `:1880` Lokal** | `volunteer_fsm.js` terpurge; `_setHtmlIfChanged` sudah ada di `cad_workspace_controller.js`; tidak menghalangi deploy server. |
