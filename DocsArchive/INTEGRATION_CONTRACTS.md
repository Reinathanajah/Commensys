# COMMENCYS — CONSOLIDATED INTEGRATION, AI, & DOMAIN CONTRACTS (`DocsArchive/INTEGRATION_CONTRACTS.md`)

> **Peran Dokumen:** Satu sumber kebenaran (*Single Source of Truth*) bagi seluruh kontrak teknis lintas-permukaan Commensys: charter Non-112, auth/JIT, SOS/media/R2/GC, privasi koordinat & broadcast `5 km`, OSRM/Geocoder, DBSCAN & Admin CLI `:1880`, skema PostgreSQL 16 + PostGIS (`000`–`v2/012`), ruang kunci Redis + 9 Invariant, protokol non-blocking **Laya AI (`laya-serve v0.1.0`)**, serta backlog delivery aktif (`FASE 1–3`).  
> **Pendamping Wajib:** [`AGENTS.md`](../AGENTS.md), [`CONSTRAINT.md`](../CONSTRAINT.md), [`DESIGN.md`](../DESIGN.md), dan [`DEPLOY_FLOW.md`](../DEPLOY_FLOW.md).

---

## 1. Charter Produk & Batasan Non-112/SPGDT 119

1. **Batas Layanan Darurat:** Commensys adalah platform pelaporan insiden dan koordinasi relawan komunitas — **bukan** pengganti layanan darurat resmi (`110`, `112`, `113`, `118`, `119` / SPGDT). Tanda terima sistem (`acknowledged`) tidak pernah diklaim sebagai konfirmasi tim penyelamat resmi telah berangkat.
2. **Integritas Catatan Pelapor (*Immutability*):** Laporan awal pelapor tidak boleh ditimpa secara destruktif; koreksi triase/metadata operator (`POST /api/incidents/{id}/correct`), penyesuaian status admin (`POST /api/incidents/{id}/status`), dan penghapusan event oleh admin (`POST /api/incidents/{id}/purge`, `DELETE /api/incidents/{id}`) menjaga riwayat audit serta memancarkan notifikasi satu arah terstruktur (`admin_triage_updated`, `admin_status_adjusted`, `admin_event_purged`) ke `GET /api/notifications` + `/ws/alerts`.
3. **Kesiapan Keputusan Manusia:** Penawaran relawan tidak pernah memalsukan persetujuan — relawan wajib menekan **Terima** (`/accept`) atau **Tolak** (`/reject`) secara eksplisit; pembatalan relawan (`abandon`) turut mencatat notifikasi `volunteer_abandoned` ke kotak widget pelapor.

---

## 2. Autentikasi, Hash `scrypt$`, Multi-Admin, & Guard Akun

1. **JWT & `scrypt$` Password Hashing ([`backend/app/auth/crypto.py`](../backend/app/auth/crypto.py), [`tokens.py`](../backend/app/auth/tokens.py)):**
   - Autentikasi API memakai Bearer JWT (`PyJWT` `HS256`) dan OTP Email (Resend HTTP API via `EMAIL_AUTH_ENABLED`, `RESEND_API_KEY`, `EMAIL_FROM`). Header placeholder `Authorization: Dev <role>:<id>`, Keycloak, Mailpit, dan `smtplib` telah dieliminasi permanen.
   - Hash sandi menggunakan `scrypt$<salt_hex>$<digest_hex>` / `scrypt$<n>$<salt_hex>$<digest_hex>` dengan verifikasi waktu-konstan (`hmac.compare_digest`). Override `COMMENCYS_FAST_TEST_KDF=1` hanya diperbolehkan di lingkungan pengujian terisolasi (`test/conftest.py`) tanpa melemahkan produksi (`n = 2**14`).
2. **Invarian Admin, JIT Elevation, & Penghapusan Akun:**
   - Admin terproteksi memakai single-use JIT token (`x-jit-token`, TTL `900s` di Redis `jit:token:{jti}` via [`tokens.py`](../backend/app/auth/tokens.py)) sebelum mengakses operasi sensitif seperti bundel paket CLI dan konfigurasi remote.
   - *(Port `:8081` & `/api/auth/widget-session` telah dipurge; klien utama & Widget Pinched-Pipe `/widget-home` berbagi sesi `/api/auth/*`, notifikasi satu arah `/api/notifications` + `POST /api/notifications/seen`, serta Android launcher widget di `android/.../widget/`.)*
   - **`DELETE /api/auth/me` & Last-Admin Guard:** Mencegah penghapusan akun admin aktif terakhir (`HTTP 400`); saat penghapusan akun sah berjalan (`HTTP 200`), sistem mencabut JTI aktif, membersihkan jejak presensi & Redis (*0ms footprint purge* via `state_invariants.py`), sehingga pin hantu tidak tersisa di peta.
3. **Produksi vs Sandbox Dummy Gate ([`dummy_users_router.py`](../dummy/backend/app/routers/accounts/dummy_users_router.py)):**
   - Endpoint dummy (`/api/admin/dummy-users*`, `/api/users*`) ditolak otomatis dengan `HTTP 403` saat `is_production_env` aktif; akun uji sandbox terisolasi di lingkungan non-produksi/test saja.

---

## 3. SOS Offline Idempotency, Media HTTP 206, Cloudflare R2, & Retention GC

1. **Idempotensi SOS & Antrean Offline Klien:**
   - Klien menghasilkan `Idempotency-Key` persisten pada antrean pengiriman ulang offline dan mempertahankannya lintas-retry; replay di backend ([`idempotency_guard.py`](../backend/app/workflow/idempotency_guard.py)) mengembalikan `HTTP 200` dengan tanda terima tiket yang sama (`public.sos_idempotency`), bukan membuat tiket ganda atau galat `500`.
2. **Hardware Permission Gate & Audio/Foto/Video Nyata:**
   - Perekaman audio & kamera di Flutter (`lib/services/media/`, `lib/widgets/voice/`) wajib memverifikasi izin perangkat keras secara eksplisit, menulis berkas sementara ke `Directory.systemTemp`, menghapus berkas temp pasca-upload, serta menampilkan pemutar audio nyata pada `ReceiptCard`.
   - Upload melalui `POST /api/media/upload` atau payload insiden menjalankan validasi *magic bytes* (`backend/app/media/validation.py`), optimasi video (`video_optimizer.py`), dan sanitasi `O(1)` fingerprint media (`incident_media.py`) agar tanda terima SOS tetap `< 15 ms`.
3. **Streaming `Range 206`, Offload R2 SigV4, & GC TTL `168h`:**
   - `GET /api/media/{media_id}` ([`hot_cache.py`](../backend/app/media/hot_cache.py), [`media_router.py`](../backend/app/routers/ops/media_router.py)) mendukung `Accept-Ranges: bytes` / `206 Partial Content`, header `X-Content-Type-Options: nosniff`, dan cache privat *immutable*.
   - Adapter **Cloudflare R2** via SigV4 stdlib murni ([`r2_adapter.py`](../backend/app/media/r2_adapter.py)) `[CODE LIVE · EXT INFRA PENDING]`: ketika R2 terhubung, pointer metadata disimpan di `media_blobs` (`storage_provider='cloudflare_r2'`, `data=NULL`); selama Resend/Cloudflare eksternal belum dihubungkan, fallback `local_db` + `.local/media/` berjalan normal. Kegagalan tulis DB `media_blobs` dicatat pada log warning dan telemetri `/health/dependencies` (`get_media_blob_metrics()`).
   - [`retention.py`](../backend/app/media/retention.py) menghapus objek R2, berkas lokal, dan baris `media_blobs` secara berkala khusus bagi tiket terminal (`resolved` / `cancelled`) yang melewati `MEDIA_RETENTION_HOURS=168`, tanpa menyentuh tiket aktif.

---

## 4. Privasi Koordinat, WebSocket `/ws/alerts`, Broadcast `5 km`, & Audit Append-Only

1. **Pembatasan Presisi Koordinat ([`backend/app/presence/coordinates.py`](../backend/app/presence/coordinates.py)):**
   - `COARSE_DECIMALS = 3` (~110 m). Koordinat presisi penuh hanya terlihat oleh admin terautentikasi, relawan yang sudah menerima/ditawarkan tugas (`accepted_by`/`offered_to`), atau pelapor terverifikasi pemilik tiket (`reporter_verified=True` dan `reporter_ref == actor.id`).
   - Frame WebSocket publik/relawan wajib di-*strip* dari `_scope` dan `_FORBIDDEN_WS_COORD_KEYS` ([`broadcaster.py`](../backend/app/realtime/broadcaster.py)) sebelum dikirim ke socket klien.
2. **Kontrak Keepalive & Multi-Worker Fanout WebSocket ([`ws_alerts.py`](../backend/app/realtime/ws_alerts.py), [`redis_fanout.py`](../backend/app/realtime/redis_fanout.py)):**
   - `/ws/alerts` menjawab keepalive `{"type": "ping"}` -> `{"type": "pong"}` dan menolak/mengabaikan seluruh perintah mutasi via WebSocket (semua mutasi hanya via REST terautentikasi).
   - Siaran kartu `broadcast` dibatasi radius aktif (`BROADCAST_RADIUS_M=5000.0`, rentang admin `500–50000 m`), sementara tiket `offered_to`/`accepted_by` tetap lolos walaupun relawan bergerak keluar radius.
3. **Database Audit Append-Only (`001_initial_schema.sql` & `002_integration_extensions.sql`):**
   - Tabel `public.audit_log` menegakkan prinsip *append-only* pada level hak akses PostgreSQL (`GRANT SELECT, INSERT ON TABLE public.audit_log` untuk `commencys_app`, tanpa `UPDATE`/`DELETE`/`TRUNCATE`), sedangkan `public.security_audit_log` merekam peristiwa keamanan (`SYSTEM-ADMIN`, akses kontak, perubahan konfigurasi). Penghapusan event oleh admin menyimpan tombstone (`purged_by_admin=True`, `status=cancelled`) sehingga antrean tersaring bersih tanpa mematahkan FK audit.

---

## 5. Relawan Multi-Penerima, OSRM ETA, & Geocoder Indonesia

1. **Multi-Volunteer Acceptance & App Alerts/Map:**
   - Satu tiket `broadcast` / `offered` dapat ditawarkan dan diterima oleh banyak relawan (`accepted_volunteer_ids`, [`offer_ops.py`](../backend/app/routers/incidents/offer_ops.py)) hingga batas `MAX_EVENT_PARTICIPANTS=10` melalui alur App utama (`AlertsScreen`, `HomeTicketDetailDialog`, `MapScreen`).
   - `GET /api/volunteer/tasks` selalu mengembalikan `list` JSON dan meneruskan metadata radius lewat header `X-Broadcast-Radius-M`, `X-Location-Status`, dan `X-Recommended-Count`.
2. **Rute ETA (`409` Pra-Accept), Geocoder Indonesia, & Multi-Profil OSRM:**
   - `GET /api/eta` wajib menolak dengan `HTTP 409 Conflict` sebelum relawan menekan **Accept**; pra-terima hanya memakai pratinjau rute aman (`/api/volunteer/tasks/{id}/route-preview`) lewat multi-profil OSRM MLD lokal (`osrm_client.py`, `osrm_endpoints.py`: car `:5000`, motorcycle `:5001`, foot `:5002`, cache L1/L2 Redis `route:v1:`, plus fusi trafik TomTom opsional, serta fallback geodesik jujur `estimate_only=True`).
   - Geocoder Indonesia & batas wilayah (`/api/geo/{search,reverse,wilayah/*}`) aktif lewat [`backend/app/routing/geocoder/`](../backend/app/routing/geocoder/) dengan singleflight & cache `geo:{rev,fwd}:v2:*`.
   - Cooldown pembaruan lokasi `live:cooldown:{uid}` = `3` detik; progres pipeline monotonik (`GET /api/incidents/{id}/pipeline`) menjaga privasi PII responder via `can_view_responder_pii`.

---

## 6. DBSCAN (`150 m`, `30 mnt`), Admin Web CAD, & CLI `:1880`

1. **Algoritma DBSCAN Spatio-Temporal ([`backend/app/triage/clustering.py`](../backend/app/triage/clustering.py)):**
   - Parameter kanonik: `eps_m = 150.0` meter (Haversine), `window_minutes = 30`, `min_samples = 2`, `metric="precomputed"`, pencocokan kategori fleksibel (`sos`/`other` memanfaatkan `ai_category`), serta kunci `cluster_split_locked` agar `POST /api/incidents/{id}/split` persisten dan tidak ditautkan ulang otomatis.
2. **Admin Web CAD & Distributable CLI (`:1880`, Zero `.html` Routes):**
   - Shell Admin CAD disajikan secara dinamis di backend (`/`, `/admin` di [`health_router.py`](../backend/app/routers/ops/health_router.py) & [`dynamic_shell.py`](../backend/app/admin/dynamic_shell.py)).
   - CLI [`tools/commencys_admin_cli.mjs`](../tools/commencys_admin_cli.mjs) & [`tools/admin_cli/`](../tools/admin_cli/) hanya bind `127.0.0.1:1880` secara default, membaca kredensial dari `stdin`, menyimpan `settings.json` (`scrypt$` hash, 32-byte random `credentialSecret`) dan `flows_cred.json` terenkripsi **AES-256-GCM** (`alg: "aes-256-gcm"`, AAD `"commencys-nodered-cred-v1"`, format `$`: `nonce:ciphertext:tag`, derivasi kunci `SHA-256(credentialSecret)` di [`flows_persistence.py`](../backend/app/admin/flows_persistence.py) & [`crypto_vault.mjs`](../tools/admin_cli/crypto_vault.mjs)), mendaftarkan atestasi perangkat Ed25519, serta memverifikasi SHA-256 per berkas saat mengunduh paket UI.
   - Lapisan pertahanan ingress backend ([`backend/app/security_guard/`](../backend/app/security_guard/)): `payload_inspector.py` (anti-XSS/SQLi/prototype-pollution & batas kedalaman), `rate_limiter.py`, `http_policies.py` (CSP, CSRF cookie, `X-Frame-Options: DENY`), `ssrf_dns.py` (blokir `169.254.169.254` & skema non-HTTP), dan `client_resolver.py` (proxy trust).

---

## 7. Arsitektur Data 3-Tier, Ruang Kunci Redis, & 19 Tabel PostgreSQL Kanonik

### A. Tabel Kanonik PostgreSQL 16 + PostGIS (`backend/migrations/000..011` + `v2/012`)
- **`001_initial_schema.sql`:** `public.incidents` (`geom geography(Point, 4326)` + `incidents_geom_gist`), `public.assignment_offers`, `public.notification_deliveries`, `public.audit_log` (*append-only*), `public.sos_idempotency`.
- **`002_integration_extensions.sql`:** `public.users` (17 kolom kanonik), `public.user_presence`, `public.reported_accounts`, `public.security_audit_log`, `public.system_config`, `public.media_blobs`.
- **`003_spatial_and_r2.sql`:** `user_presence.geom geography(Point, 4326)` + `idx_user_presence_geom_gist`, serta `storage_provider` & `object_key` (`data DROP NOT NULL`) pada `media_blobs`.
- **`004_user_survey_and_matching.sql`:** `public.user_surveys` (`user_id PK REFERENCES users(id) ON DELETE CASCADE`, `profession`, `interest_text`, `survey_profile JSONB`, `offer_opt_in`).
- **`005_schema_parity_and_audit_hardening.sql`:** `public.schema_migrations`, penyelarasan `incidents.voice_duration` (`TEXT`) & `incidents.laya_advice` (`JSONB`), pelonggaran `NOT NULL` pada `reported_accounts.reviewed_by` & `security_audit_log`, serta hak `commencys_app`/`commencys_readonly`.
- **`006`–`008`:** `user_blocks`, `user_mutes`, `user_timezones` (`tz_offset_minutes`), & slot `incidents.{video_url, media_items JSONB}`.
- **`009`–`011`:** `call_signals`, `call_locks`, `admin_devices` + `device_id` audit, serta `dismissed_by_admin` / `dispatched_notifications` pada `reported_accounts`.
- **`v2/012_optimistic_version_and_delta_sync.sql`:** Optimistic locking `incidents.version`, `incidents.updated_at`, `idx_incidents_updated_at`, & `idx_audit_log_seq`.
- **Tabel Pendamping Fallback Internal (`backend/app/persistence/db.py`):** `live_presence_fallback` dan `user_blocks_fallback`.

### B. Kontrak Ruang Kunci Redis (`backend/app/cache/`)

| Pola Kunci | Tipe | TTL Default | Fungsi Utama |
|---|---|---|---|
| `live:user:{uid}` | `STRING` (JSON) | `300s` | Snapshot presensi aktif (`lat`, `lng`, `accuracy_m`, `updated_epoch`) |
| `live:cooldown:{uid}` | `STRING` (`"1"`) | `3s` | Pembatas spam pembaruan lokasi (`SET ... NX`) |
| `active_users` · `active_users:geo` | `ZSET` · `GEO` | Jendela `300s` | Daftar & indeks geospasial `user_id` aktif (`GEOADD`/`GEOSEARCH`) |
| `auth:session:{jti}` · `auth:user-sessions:{uid}` | `STRING` · `SET` | Sisa umur JWT | Micro-cache sesi & indeks pencabutan massal per user |
| `otp:{purpose}:{challenge_id\|uid}` | `STRING` | `300s` | Tantangan OTP atomik (`CONSUME_IF_MATCH_LUA`) |
| `jit:token:{jti}` | `STRING` | `900s` | Token JIT admin sekali-pakai (`CONSUME_IF_MATCH_LUA`) |
| `rl:{scope}:{subject}` | `STRING` (int) | `60s`–`900s` | Penghitung rate-limit atomik (`INCR_WITH_TTL_LUA`) |
| `broadcast:active:user:{uid}` | `STRING` | Sampai terminal | Penjaga 1 broadcast aktif per pelapor (`409` duplikat) |
| `incident:offered:{id}` · `incident:accepted:{id}` | `SET` | Sampai terminal | Sinkronisasi multi-offer & multi-volunteer acceptance |
| `laya:triage:{sha256}` | `STRING` (JSON) | `600s` | Cache triase semantik Laya 3-tier |
| `route:v1:*` · `geo:{rev,fwd}:v2:*` | `STRING` (JSON) | `90s` / dinamis | L2 Redis cache rute OSRM & hasil geocoder Indonesia |
| `notif:seen_ver:{uid}` · `notif:{seq,queue,dedup}:{uid}` | `STRING` / `INT` / `LIST` / `SET` | `30d` | Watermark & antrean notifikasi widget atomik (`PUSH_USER_NOTIF_LUA`, `<=100`) |
| `cache:{directory:members,presence:online,incidents:public,admin:graph}` | `STRING` (JSON) | Dinamis | Hot cache baca cepat dengan invalidasi aktif (`state_invariants.py`) |

### C. Ringkasan 9 Invariant Data Lintas Permukaan
1. **Dual-Write & Union Read Self-Healing:** `resolve_union_presences` menggabungkan Redis + SQL (`<= 300s`) dan memulihkan key Redis yang hilang saat cold restart.
2. **Cooldown Presensi Anti-Sticky Rollback:** `live:cooldown:{uid}` otomatis dihapus jika penulisan presensi gagal.
3. **Lua Atomik:** `INCR_WITH_TTL_LUA` dan `CONSUME_IF_MATCH_LUA` berjalan identik di Redis nyata maupun `MemoryRedisFallback`.
4. **Session Micro-Cache L1+L2:** L1 RAM [`session_cache.py`](../backend/app/cache/session_cache.py) (`SESSION_MEM_TTL_S = 2.5`, `MAX_SESSION_MEM_CACHE = 25_000`) -> L2 Redis -> Store.
5. **0ms Footprint Purge:** Logout, ganti sandi, atau hapus akun membersihkan sesi, presensi, OTP, dan hot cache seketika.
6. **Secret Hygiene & Test Isolation:** `COMMENCYS_FORCE_MEMORY_REDIS=1` & `EMAIL_AUTH_ENABLED=0` dikunci di [`test/conftest.py`](../test/conftest.py).
7. **Single Active Broadcast per Reporter:** Pelapor terverifikasi hanya boleh memiliki satu tiket broadcast aktif sekaligus (non-replay -> `409`).
8. **Multi-Volunteer Offer & Acceptance:** Banyak relawan dapat menerima broadcast yang sama tanpa saling memutus sebelum resolusi.
9. **Resilience Lintas-Worker & Failover `< 0.4s`:** `RedisClientProxy` jatuh ke `MemoryRedisFallback` dalam `< 0.4s`; `can_reach_cluster_subscribers` (`intake_ops.py` + `ws_alerts.py`), `drain_pending_triage_cycle` (`pending_sweeper.py`, backoff `30s..600s`), `redis_fanout.py`, dan `retention.py` menjaga konsistensi pasca-restart.

---

## 8. Protokol Non-Blocking Laya AI (`laya-serve v0.1.0`) & Pipeline Media

1. **Permukaan Endpoint Sah (dari `.env`: `LAYA_BASE_URL`, `LAYA_API_KEY`, `LAYA_CLASSIFY_PATH`, `LAYA_TIMEOUT_S`):**
   - `GET /health` (`{"status": "ok", "loaded": [...], "device": ...}`; worker baru restart mengembalikan `"loaded": []` sehingga startup/probe memicu warmup asinkron `~35s`).
   - `POST /v1/systemone` & `POST /v1/systemone/batch` (canonicalizer memangkas sufiks `/laya`, `/predict`, `/classify` warisan). Payload wajib memakai `"state"` (`str`) dan `"questions"` bertipe `"choice"`/`"score"`/`"noul"` dengan `"instructions"` & `"criteria"` (`"boolean"` dan `"options"` ditolak `HTTP 422`).
2. **Temuan Empiris ML & Kalibrasi Live ([`laya_systemone_schema.py`](../backend/app/triage/laya_systemone_schema.py), [`laya_normalizer.py`](../backend/app/triage/laya_normalizer.py), [`laya_client.py`](../backend/app/triage/laya_client.py)):**
   - **Kriteria Dwibahasa:** Bahasa Indonesia tanpa diakritik menyebabkan auto-router model sering fallback ke `"english"`; `SYSTEMONE_CATEGORY_CRITERIA` ditulis dwibahasa (Inggris + kata kunci darurat Indonesia).
   - **Single-Checkpoint Pinning & `USE_TF=0`:** Pin satu checkpoint residen (`mmBERT-base`, ~1.5 GB RSS) untuk mencegah OOM `502`, dan set `USE_TF=0` sebelum impor `laya` lokal untuk mencegah deadlock `abseil`.
   - **Kalibrasi & Guard Label:** `TEMPERATURE_SCALE = 1.65`, `margin_needs_review < 0.15 -> needs_review = True`, dan hybrid guard `looks_like_facility_maintenance` untuk menjaga recall kategori `facility`/`other`.
   - **Category-Only + Urgensi Deterministik:** Backend hanya mengirim 1 pertanyaan `category` ke `/v1/systemone` (~50% lebih hemat token), menghitung `ai_suggested_urgency` secara deterministik via `infer_urgency()`, dan menjaga tiket SOS (`is_sos=True`) tetap `category="sos"` / `P1` (*advisory only*).
3. **Alur Latensi Mendekati Nihil:**
   - Jalur kritis `POST /api/sos` & `/api/incidents` menjawab `HTTP 201` dalam `< 15 ms` dengan `O(1)` media fingerprint (`incident_media.py`) + heuristik awal + WS broadcast.
   - Worker asinkron [`enrich_runner.py`](../backend/app/triage/enrich_runner.py) memperkaya teks via [`media_enrichment.py`](../backend/app/media/media_enrichment.py) (voice transcript / metadata foto), mengecek cache semantik `laya:triage:{sha256}` (`TTL 600s`), menggabungkan permintaan serentak via micro-batch coalescer (`laya_client.py`), memproteksi `LAYA_BASE_URL` dengan anti-SSRF (`ssrf_dns.py`), dan **selalu** tetap menjalankan penautan klaster DBSCAN + reverse geocoding meskipun inferensi Laya gagal.

---

## 9. Backlog Aktif & Status Cutover (`FASE 1–3`)

Mayoritas target `FASE 1`, `FASE 2A`, dan `FASE 2B` sudah **`[LIVE]`** di `main` (PostGIS `000`–`v2/012`, Geocoder Indonesia, 3-profil OSRM MLD `:5000–:5002` + TomTom + L2 Redis cache, broadcast `5 km` + anti-leak WS, dummy `403` prod gate, serta penghapusan permanen `web/src/volunteer/*` & `:8081`). Item tersisa yang masih terbuka:

| Area | Status | Ringkasan Celah / Pekerjaan Tersisa |
|---|---|---|
| **Cutover Infra Eksternal (`Resend` & `Cloudflare R2/Tunnel/WAF`)** | **`[CODE LIVE · EXT INFRA PENDING]`** | Adapter kode (`email_mailer.py`, `r2_adapter.py`, `retention.py`, `configure_cloudflare.py`) sudah live & teruji luring; tinggal sambungkan kredensial & DNS `commensys.my.id` per [`DEPLOY_FLOW.md`](../DEPLOY_FLOW.md). |
| **Flutter Mobile Sync (`FASE 1 A4–A6` & `FASE 2B 3.2`)** | **`[PENDING — MOBILE]`** | (1) Filter `deduplicatedInto` pada tab non-terminal di `lib/screens/alerts/alerts_data_helper.dart`; (2) rekonsiliasi `frame['incident']?['id']`, `frame['incident_ids']`, `queue.refresh`, & `admin.graph_updated` di `lib/services/coherence/ws_sync_bridge.dart`; (3) opsional parameter `clearCluster` di `lib/models/incident.dart` & header `X-Broadcast-Radius-M` di `api_workflow_endpoints.dart`. |
| **Admin Policy Knob (`FASE 2B 3.3`)** | **`[PENDING — OPTIONAL ADMIN]`** | Ekspos `broadcast_radius_m` (`500..50000`) pada `AdminFlowUpdateRequest` (`backend/app/schema_models/admin.py`) + ring visual kebijakan di `web/src/cad/map/cad_map_overlays.js`. |
| **Admin CAD Reactivity (`FASE 3`)** | **`[DEFERRED / CLI-ONLY :1880]`** | Opsional zero-build reactivity (`@preact/signals-core` + `@xstate/store` di `web/assets/vendor/` + keyed Leaflet marker pool) khusus pemolesan CLI `:1880` lokal (`_setHtmlIfChanged` dasar sudah aktif di `cad_workspace_controller.js`). |
| **Horizontal Multi-Worker Penuh (`--workers >= 2`)** | **`[PLANNED]`** | Pensiun bertahap cermin RAM proses `_store` / `_users_by_id` menuju query terindeks Postgres + Redis penuh (OCC `v2/012`, `app.state` DI, dan Redis Pub/Sub sudah aktif sebagai fondasi). |
