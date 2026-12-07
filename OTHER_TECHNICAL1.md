# OTHER_TECHNICAL1.md — Rancangan Backup & Restore PostgreSQL/PostGIS serta Rotasi Secret

> **Branch Kerja:** `PunyaRei` (terisolasi penuh dari `main` agar tidak mengganggu perombakan desain yang sedang berlangsung).  
> **Lingkup Dokumen:** Rancangan teknis menyeluruh untuk (1) **Backup & Restore PostgreSQL 16 + PostGIS** dengan uji restore bulanan otomatis dan *UU PDP Tombstone Replay*, serta (2) **Manajemen & Rotasi Secret** mencakup dual-key JWT (`kid`), jadwal rotasi 90 hari, dan audit `gitleaks` seluruh riwayat Git.  
> **Keterkaitan Dokumen:** [`CONSTRAINT.md`](CONSTRAINT.md) · [`DEPLOY_FLOW.md`](DEPLOY_FLOW.md) · [`SECURITY.md`](SECURITY.md) · [`OTHER_TECHNICAL2.md`](OTHER_TECHNICAL2.md).  
> **Aturan Mutlak:** Zero nilai rahasia `.env` di dokumen, skrip, maupun log; setiap modul baru wajib `<= 350 LOC` dan McCabe `CC <= 20`.

---

## 1. Prinsip Arsitektur Data & Batas Tanggung Jawab Tier

Sebelum merancang backup, batas ketahanan data lintas-tier Commensys ditetapkan secara eksplisit:

| Tier | Teknologi | Peran Kanonik | Kebijakan Backup |
|---|---|---|---|
| **Tier 1 — System of Record** | PostgreSQL 16 + PostGIS (`STATE_BACKEND=postgres`, migrasi `000`–`v2/012`+) | Seluruh data permanen: `users`, `user_surveys`, `incidents`, `assignment_offers`, `media_blobs` metadata, `reported_accounts`, `audit_log`, `system_config`, `admin_devices`, `deletion_tombstones`, `user_consents` | **WAJIB backup terenkripsi + PITR + restore drill bulanan + tombstone replay** |
| **Tier 2 — Cache & Ephemera** | **Redis** (`REDIS_URL` TCP / Upstash REST) | **Diperlakukan 100% sebagai CACHE & EPHEMERA** (rate-limiter Lua, micro-cache sesi `SessionMicroCache`, pub/sub fanout `commencys:ws:alerts`, route L2 cache, mirror TTL OTP/cooldown) | **TIDAK di-backup (ephemeral by design).** Bila Redis hilang total atau di-flush, backend otomatis *auto-degrade* ke `MemoryRedisFallback` (`< 0.4s`) dan melakukan re-hidrasi dari PostgreSQL tanpa kehilangan data kanonik. |
| **Tier 3 — Object Storage** | Cloudflare R2 Private Bucket (`backend/app/media/r2_adapter.py`) | Media lampiran insiden (TTL GC 168 jam) + **bucket/prefix terpisah untuk arsip backup terenkripsi & ledger tombstone** | Prefix `backups/` & `tombstones/` menggunakan **kredensial R2 terpisah** (bukan kredensial media runtime) dan aturan lifecycle bucket |

> **Pernyataan Eksplisit Redis:** Redis pada Commensys **bukan penyimpanan persisten**. Tidak ada fitur baru yang boleh menyimpan data bisnis kanonik hanya di Redis tanpa persistensi PostgreSQL. Seluruh skrip Disaster Recovery (DR) cukup memulai ulang atau me-flush Redis kosong pasca-restore PostgreSQL agar tidak ada state basi (*stale session/revocation mismatch*).

---

## 2. Backup & Restore PostgreSQL 16 + PostGIS

> **Prinsip Dasar:** *Backup yang belum pernah diuji restore secara otomatis belum dapat disebut backup.*

### 2.1 Arsitektur 3 Lapisan Pemulihan

```mermaid
flowchart LR
    PG["PostgreSQL 16 + PostGIS\n(Neon Cloud / Ubuntu Bare-Metal)"]
    PITR["Lapisan 1: Neon PITR\n(Pemulihan menit-ke-menit)"]
    DUMP["Lapisan 2: Daily pg_dump\n(format=custom -> age encrypt -> SHA-256)"]
    R2B["Cloudflare R2 Private Prefix\nbackups/postgres/YYYY/MM/*.dump.age"]
    R2T["Cloudflare R2 Append-Only Ledger\ntombstones/deleted_accounts/*.json.age"]
    DRILL["Lapisan 3: Monthly Restore Drill\n(GitHub Actions + postgis:16-3.5)"]
    REPLAY["UU PDP Tombstone Replay\n(Hapus ulang akun terhapus)"]
    SMOKE["Migrasi + Integrity & API Smoke\n+ Catat RTO/RPO"]

    PG --> PITR
    PG --> DUMP --> R2B
    PG -. "DELETE /api/auth/me" .-> R2T
    R2B --> DRILL
    R2T --> REPLAY
    DRILL --> REPLAY --> SMOKE
```

### 2.2 Lapisan 1 — Audit & Retensi Neon PITR

Berdasarkan konfigurasi runtime proyek yang menggunakan PostgreSQL cloud (Neon), PITR (*Point-in-Time Recovery*) Neon merupakan garis pertahanan pertama untuk kesalahan manusia (*accidental `DELETE`/`DROP`*) dan korupsi jangka pendek:

1. **Verifikasi Plan & Window Retensi PITR:**
   - Periksa jendela history retention aktual di Neon Console (atau lewat `NEON_API_KEY` pada script audit non-destruktif):
     - Free tier: **24 jam** (atau batas storage history)
     - Launch tier: **7 hari**
     - Scale tier: **14–30 hari**
   - Dokumentasikan nilai `history_retention_seconds` aktual pada `RUNBOOK.md` saat go-live.
2. **Mengapa Neon PITR Saja Tidak Cukup:**
   - Tidak melindungi dari kompromi akun Neon, suspensi billing, atau penghapusan proyek (*blast radius* satu vendor).
   - Tidak menghasilkan arsip terenkripsi mandiri yang diverifikasi secara independen dengan kunci di luar vendor DB.

### 2.3 Lapisan 2 — Workflow Terjadwal `pg_dump` Terenkripsi ke Cloudflare R2

#### A. Target Artefak & Modul Baru
| Komponen | Path Rencana | Tanggung Jawab |
|---|---|---|
| Skrip Backup Terenkripsi | `backend/scripts/ops/backup_postgres_r2.py` (`<= 250 LOC`) | Menjalankan `pg_dump`, enkripsi `age`, hitung SHA-256, upload via SigV4 ke R2 prefix `backups/postgres/` |
| Helper R2 Ops | `backend/scripts/ops/r2_ops_client.py` (`<= 180 LOC`) | Memakai ulang `build_sigv4_headers` dari [`r2_adapter.py`](backend/app/media/r2_adapter.py) dengan kredensial khusus `BACKUP_R2_*` (isolasi prinsip *least privilege* dari media runtime) + dukungan `LIST` prefix |
| Workflow Harian | `.github/workflows/db_backup_daily.yml` | Jadwal harian `0 19 * * *` UTC (02:00 WIB) + `workflow_dispatch`, terikat GitHub Environment `production-backup` |

#### B. Pipeline Eksekusi Backup Harian
1. **Dump Read-Only & Konsisten:**
   - Menggunakan koneksi role read-only (`commencys_readonly` atau koneksi direct non-pooler Neon untuk menghindari batasan transaksi PgBouncer):
     ```bash
     pg_dump \
       --format=custom \
       --compress=6 \
       --no-owner \
       --no-privileges \
       --lock-wait-timeout=30000 \
       --file="$TMP_DIR/commensys-${TS}.dump" \
       "$BACKUP_POSTGRES_DIRECT_URL"
     ```
   - Catatan: `--format=custom` mendukung paralelisasi `pg_restore` dan verifikasi daftar isi (`pg_restore --list`).
2. **Enkripsi Sebelum Meninggalkan Runner (`age` Asimetris):**
   - Enkripsi file dump menggunakan **`age`** dengan **public key** (`BACKUP_AGE_RECIPIENT`, tidak bersifat rahasia untuk dekripsi — runner backup harian **tidak pernah** memegang private key dekripsi!).
   - Menghasilkan `commensys-<YYYYMMDDTHHMMSSZ>.dump.age`.
3. **Manifest Integritas:**
   - Buat `commensys-<TS>.manifest.json` berisi:
     - `backup_id`, `created_at_utc`, `schema_migration_head` (nilai terakhir dari `public.schema_migrations`), `plaintext_sha256`, `ciphertext_sha256`, `ciphertext_bytes`, `pg_server_version`, `retention_tier` (`daily` | `weekly` | `monthly`).
4. **Upload ke R2 & Retensi Terkendali (GFS Selaras UU PDP):**
   - Upload `.dump.age` dan `.manifest.json` ke prefix `backups/postgres/YYYY/MM/`.
   - Prune otomatis backup kedaluwarsa agar selaras dengan batas retensi UU PDP ([`OTHER_TECHNICAL2.md`](OTHER_TECHNICAL2.md)):
     - **Harian:** simpan **7 hari**
     - **Mingguan (Minggu):** simpan **28 hari**
     - **Bulanan (tanggal 1):** simpan **90 hari** (batas keras maksimal backup mengandung data operasional; tidak ada backup tak terbatas).
   - Hapus seluruh berkas temporer di runner pada blok `finally:`.

### 2.4 Lapisan 3 — Monthly Automated Restore Drill & Pengukuran RTO/RPO

#### A. Target Artefak
| Komponen | Path Rencana | Tanggung Jawab |
|---|---|---|
| Skrip Restore Drill | `backend/scripts/ops/restore_drill.py` (`<= 250 LOC`) | Mengunduh backup terbaru dari R2, dekripsi, restore ke PostGIS container, jalankan migrasi, replay tombstone, smoke test, hitung RTO/RPO |
| Workflow Bulanan | `.github/workflows/db_restore_drill.yml` | Jadwal bulanan `0 20 1 * *` UTC + `workflow_dispatch`, service `postgis/postgis:16-3.5`, Environment `backup-drill` |

#### B. Tahapan Restore Drill Otomatis (Wajib Lulus 100%)
1. **Mulai Timer `t_start`** (`time.monotonic()`).
2. **Fetch & Verify:** Ambil manifest terbaru dari R2, unduh `.dump.age`, verifikasi `ciphertext_sha256`. Catat **`RPO_seconds = now_utc - manifest.created_at_utc`**.
3. **Decrypt:** Dekripsi memakai `BACKUP_AGE_PRIVATE_KEY` (hanya tersedia di Environment `backup-drill` dan vault DR offline) dan verifikasi `plaintext_sha256`.
4. **Provision & Restore:**
   - Jalankan `000_init_roles.sql` pada container `postgis/postgis:16-3.5`.
   - Eksekusi `pg_restore --no-owner --no-privileges --exit-on-error --dbname "$DRILL_DB_URL"`.
5. **Migration Parity Check:**
   - Jalankan `python -B backend/scripts/apply_migrations.py --dsn "$DRILL_DB_URL"` untuk memastikan migrasi `000`–`v2/012`+ tetap idempoten di atas hasil restore.
6. **UU PDP Tombstone Replay (Wajib):**
   - Eksekusi `replay_tombstones.py` (Bagian 2.5) dan verifikasi 0 akun bertombstone yang masih tersisa di `public.users`.
7. **Integrity & Runtime Smoke Test:**
   - Verifikasi seluruh tabel inti dapat di-query (`users`, `incidents`, `audit_log`, `system_config`, `schema_migrations`).
   - Verifikasi PostGIS (`SELECT COUNT(*) FROM incidents WHERE geom IS NOT NULL AND NOT ST_IsValid(geom)` == `0`).
   - Verifikasi integritas hash-chain `public.audit_log`.
   - Boot aplikasi FastAPI terhubung ke DB hasil restore + cek `GET /health`, `GET /health/database` (`reachable=true`), dan `GET /api/incidents`.
8. **Catat & Publikasikan Metrik RTO/RPO:**
   - Hitung `RTO_seconds = time.monotonic() - t_start`.
   - Tulis laporan ringkas ke GitHub Actions Step Summary & artifact JSON (`rto_seconds`, `rpo_seconds`, `restored_tables_count`, `tombstones_replayed`, `audit_chain_valid`).
   - **Target SLA Tahap Awal:**
     - **RPO:** `<= 24 jam` (backup harian R2) / `<= 5 menit` (Neon PITR).
     - **RTO:** `<= 30 menit` (eksekusi restore + replay + cutover).
   - Jika drill gagal: workflow berstatus `FAILED` dan mengirim notifikasi alert ke maintainer (tidak boleh diam-diam gagal).

### 2.5 UU PDP Tombstone Registry & Post-Restore Deletion Replay (Anti-Resurrection)

**Masalah Kritis:** Jika pengguna menghapus akun lewat `DELETE /api/auth/me` pada hari Selasa, lalu pada hari Rabu terjadi insiden yang memaksa restore backup hari Senin, maka akun pengguna tersebut beserta data pribadinya akan **hidup kembali (*resurrection*)**. Ini melanggar hak penghapusan UU PDP dan menghilangkan proteksi cooldown hapus akun ([`deletion_cooldown.py`](backend/app/auth/accounts/deletion_cooldown.py)).

#### Rancangan Teknis Tombstone
1. **Skema Tabel Baru (`backend/migrations/v2/013_pdp_tombstones_and_consent.sql`):**
   ```sql
   CREATE TABLE IF NOT EXISTS public.deletion_tombstones (
       tombstone_id       TEXT PRIMARY KEY,
       user_id            TEXT NOT NULL,
       email_sha256       TEXT NOT NULL,
       deletion_kind      TEXT NOT NULL CHECK (deletion_kind IN ('self_delete', 'admin_delete')),
       deleted_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
       cooldown_until     TIMESTAMPTZ NULL, -- NULL untuk permanent admin ban
       purged_incident_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
       ledger_synced_at   TIMESTAMPTZ NULL
   );
   CREATE INDEX IF NOT EXISTS idx_deletion_tombstones_deleted_at
       ON public.deletion_tombstones (deleted_at DESC);
   ```
   *Catatan privasi:* Tabel tombstone **tidak** menyimpan nama, nomor HP, alamat, atau email mentah — hanya `user_id` teknis dan hash `email_sha256` (identik dengan `email_cooldown_digest()` di [`deletion_cooldown.py`](backend/app/auth/accounts/deletion_cooldown.py#L21-L23)).
2. **External Append-Only Tombstone Ledger di R2:**
   - Setiap kali `AuthService.delete_account()` ([`service.py`](backend/app/auth/service.py#L233)) atau `AdminUserServiceMixin.delete_managed_user()` menghapus akun:
     1. Simpan baris ke `public.deletion_tombstones` di transaksi yang sama.
     2. Tulis objek kecil terenkripsi `age` ke prefix R2 terpisah: `tombstones/YYYY/MM/<deleted_at_ms>_<tombstone_id>.json.age`.
     3. Jika R2 sementara gagal, sweeper latar belakang (`ledger_synced_at IS NULL`) melakukan retry idempoten sampai tersinkronisasi.
3. **Prosedur Replay Pasca-Restore (`backend/scripts/ops/replay_tombstones.py`):**
   - Ambil seluruh objek di `tombstones/` dengan timestamp `>= (backup_manifest.created_at_utc - 5 menit)` (margin *clock skew*).
   - Untuk setiap tombstone secara deterministik dalam transaksi:
     1. Hapus baris terkait di `public.users`, `public.user_surveys`, `public.user_consents`, `public.user_blocks`, `public.user_mutes`, `public.user_notifications`, `public.call_signals` berdasarkan `user_id`.
     2. Hapus `incidents` & `media_blobs` (serta objek R2 media terkait) untuk `purged_incident_ids` bila masih ada.
     3. Re-insert `email_sha256` ke `deleted_email_cooldowns` (`cooldown_until` atau sentinel permanent ban).
     4. Catat baris tombstone ke `public.deletion_tombstones` (idempoten `ON CONFLICT DO NOTHING`) dan tulis entri `audit_log` (`action="pdp_tombstone_replay"`).
   - Flush Redis atau jalankan `purge_user_redis_footprint()` untuk setiap `user_id` yang di-replay.

---

## 3. Manajemen & Rotasi Secret

### 3.1 Inventaris Lengkap Rahasia Commensys

Dipetakan langsung terhadap [`backend/app/config.py`](backend/app/config.py) (tanpa mencetak nilai rahasia):

| # | Kategori | Nama Env Var | Modul Konsumen | Strategi Zero-Downtime | Siklus Rotasi |
|---|---|---|---|---|---|
| 1 | **JWT Auth & JIT** | `AUTH_JWT_SECRET` (+ `AUTH_JWT_SIGNING_KEY_ID`, `AUTH_JWT_PREVIOUS_SECRET`, `AUTH_JWT_PREVIOUS_KEY_ID`) | [`backend/app/auth/tokens.py`](backend/app/auth/tokens.py) | **Dual-key aktif via header `kid`** (jendela transisi `>= 25 jam`, melampaui `AUTH_JWT_TTL_S=86400`) | 90 hari |
| 2 | **PostgreSQL / Neon** | `DATABASE_URL`, `POSTGRES_APP_PASSWORD`, `NEON_API_KEY`, `COMMENCYS_MIGRATE_URL` | [`backend/app/persistence/db.py`](backend/app/persistence/db.py), `apply_migrations.py` | Dual-role / password swap terjadwal (`commencys_app_a` <-> `commencys_app_b` atau maintenance window `< 30 dtk` di Neon) | 90 hari |
| 3 | **Redis / Upstash** | `REDIS_URL`, `UPSTASH_REDIS_REST_TOKEN`, `REDIS_API_KEY` | [`backend/app/cache/`](backend/app/cache/) | Redis bersifat cache dengan `MemoryRedisFallback`; rotasi password/token + rolling reload worker tanpa downtime API | 90 hari |
| 4 | **Cloudflare R2 & Edge** | `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `BACKUP_R2_ACCESS_KEY_ID`, `BACKUP_R2_SECRET_ACCESS_KEY`, `CLOUDFLARE_ORIGIN_VERIFY_SECRET`, `CLOUDFLARE_API_TOKEN` | [`backend/app/media/r2_adapter.py`](backend/app/media/r2_adapter.py), `r2_ops_client.py` | Buat R2 API Token baru sebelum mencabut token lama; deploy env baru -> verifikasi upload/get -> revoke token lama | 90 hari |
| 5 | **Resend (Email OTP)** | `RESEND_API_KEY` | [`backend/app/auth/email_mailer.py`](backend/app/auth/email_mailer.py) | Resend mendukung banyak API key aktif bersamaan; terbitkan key baru -> deploy -> verifikasi OTP -> hapus key lama | 90 hari |
| 6 | **Laya AI & STT** | `LAYA_API_KEY`, `STT_API_KEY` | [`backend/app/triage/laya_client.py`](backend/app/triage/laya_client.py), `media_enrichment.py` | Dukung 2 bearer token aktif pada gateway Laya saat cutover (atau reload serentak + retry sweeper non-blocking) | 90 hari |
| 7 | **TomTom (+ Geocoder/TURN)** | `TOMTOM_API_KEY`, `LOCATIONIQ_API_KEY`, `GEOAPIFY_API_KEY`, `WEBRTC_TURN_CREDENTIAL` | [`backend/app/routing/tomtom_client.py`](backend/app/routing/tomtom_client.py), `geocoder/` | Buat key baru di portal vendor -> update env -> reload; kegagalan sementara jatuh aman ke OSRM lokal | 90 hari |
| 8 | **Admin CLI Vault & Backup Key** | `ADMIN_CREDENTIAL_SECRET`, `BACKUP_AGE_RECIPIENT`, `BACKUP_AGE_PRIVATE_KEY` | `tools/admin_cli/`, `backup_postgres_r2.py` | Re-encrypt vault lokal / terbitkan pasangan kunci `age` baru (simpan kunci lama secara arsip hingga backup lama kedaluwarsa 90 hari) | 180 hari / darurat |

### 3.2 Desain Dual-Key JWT Rotation (`kid` Header) Tanpa Memutus Sesi

Saat ini [`backend/app/auth/tokens.py`](backend/app/auth/tokens.py#L40-L68) menandatangani dan memverifikasi JWT menggunakan satu `settings.auth_jwt_secret` tanpa `kid`. Jika rahasia diganti langsung, seluruh pengguna dan admin yang sedang login akan serentak mendapat `401 Unauthorized`.

#### A. Perubahan Kontrak Konfigurasi (`backend/app/config.py`)
Tambahkan field opsional berikut (mundur-kompatibel 100% dengan setup single-key saat ini):
- `auth_jwt_key_id: str = "k1"` (ID kunci aktif saat ini, mis. `"k2026q4"`)
- `auth_jwt_previous_secret: SecretStr = SecretStr("")` (kunci sebelumnya selama jendela transisi)
- `auth_jwt_previous_key_id: str = ""` (ID kunci sebelumnya, mis. `"k2026q3"`)
- Helper murni `resolve_jwt_keyring(settings)` -> `(active_kid, active_secret, {kid: secret, ...})`

#### B. Perubahan Signing & Verification (`backend/app/auth/tokens.py`)
1. **Signing (`build_auth_payload` & `encode_jit_token`):**
   - Sertakan header `headers={"kid": active_kid}` pada `jwt.encode(...)`.
   - Kunci yang dipakai **selalu** `active_secret`.
2. **Verification (`decode_access_claims` & `decode_jit_jti`):**
   - Baca header tidak terverifikasi terlebih dahulu: `hdr = jwt.get_unverified_header(token)`.
   - Validasi `hdr.get("alg") == "HS256"` (cegah *algorithm confusion*).
   - Tentukan daftar kandidat kunci:
     - Jika `kid` ada di keyring -> verifikasi **hanya** terhadap kunci milik `kid` tersebut.
     - Jika `kid` tidak ada (token legacy sebelum upgrade) -> coba `[active_secret, previous_secret]` secara berurutan.
     - Jika `kid` dikenal tapi tidak ada di keyring -> langsung tolak (`None` / `403`).
   - Pastikan log/metrik mencatat `kid` yang dipakai (bukan nilai secret!) agar operator bisa melihat kapan penggunaan `previous_kid` turun menjadi `0`.

#### C. Prosedur Rotasi JWT Zero-Downtime (3 Langkah)
| Waktu | Aksi | Status Sesi Pengguna |
|---|---|---|
| **T0 (Cutover)** | Generate secret 256-bit baru (`secrets.token_urlsafe(48)`). Set `AUTH_JWT_PREVIOUS_SECRET=<lama>`, `AUTH_JWT_PREVIOUS_KEY_ID=<kid_lama>`, `AUTH_JWT_SECRET=<baru>`, `AUTH_JWT_KEY_ID=<kid_baru>`. Reload API. | **0 sesi terputus.** Token baru bertanda `kid_baru`; token lama tetap valid via `kid_lama`. |
| **T + 25 jam** | Setelah `AUTH_JWT_TTL_S` (24 jam) + buffer 1 jam berlalu, seluruh token `kid_lama` pasti sudah kedaluwarsa alami. | 100% trafik memakai `kid_baru`. |
| **T + 25 jam (Cleanup)** | Kosongkan `AUTH_JWT_PREVIOUS_SECRET=""` & `AUTH_JWT_PREVIOUS_KEY_ID=""`, reload API. | Kunci lama resmi dicabut total. |

*Untuk rotasi darurat akibat kebocoran kunci:* langsung ganti `AUTH_JWT_SECRET` **tanpa** mengisi `AUTH_JWT_PREVIOUS_SECRET` (dan flush Redis sessions) agar seluruh token kompromi segera invalid seketika.

### 3.3 Jadwal Rotasi 90 Hari & Manajemen Penyimpanan Secret

1. **GitHub Environments (untuk CI/CD & Scheduled Jobs):**
   - Pisahkan secret ke 3 Environment terisolasi:
     - `staging` (branch `PunyaRei` / PR manual)
     - `production-backup` (hanya memegang `BACKUP_POSTGRES_DIRECT_URL`, `BACKUP_R2_*`, dan **public key** `BACKUP_AGE_RECIPIENT`)
     - `backup-drill` (memegang `BACKUP_R2_READONLY_*` dan `BACKUP_AGE_PRIVATE_KEY` khusus dekripsi drill, dengan *required reviewer* bila diubah)
2. **SOPS + `age` (untuk Server Bare-Metal Ubuntu & Tim Multi-Maintainer):**
   - Tambah `.sops.yaml` di root repo (aturan enkripsi path `deploy/secrets/*.enc.env` memakai public key `age` server + maintainer utama).
   - File `.env` mentah tetap di `.gitignore` dan tidak pernah masuk Git; saat deploy, server mendekripsi `deploy/secrets/prod.enc.env` ke `/run/commensys/runtime.env` (`chmod 600`, `tmpfs` RAM bila memungkinkan).
3. **Pengingat Otomatis Siklus 90 Hari:**
   - Metadata non-rahasia `config/secret_rotation_registry.json` menyimpan daftar kategori secret, `last_rotated_at` (`YYYY-MM-DD`), `rotation_interval_days: 90`, dan `owner`.
   - Workflow `.github/workflows/secret_rotation_reminder.yml` (mingguan `cron: '0 2 * * 1'`) memeriksa apakah ada secret berumur `>= 80 hari` (peringatan) atau `>= 90 hari` (overdue), lalu otomatis membuka/memperbarui GitHub Issue berisi checklist rotasi per provider.

### 3.4 Audit Gitleaks Seluruh Riwayat Git & Playbook Kebocoran

Saat ini [`.github/workflows/security_audit.yml`](.github/workflows/security_audit.yml) sudah menjalankan `gitleaks/gitleaks-action@v2` dengan `fetch-depth: 0`, namun perlu diverifikasi secara lokal terhadap **seluruh commit historis dan seluruh branch** serta memiliki SOP respons jelas:

1. **Perintah Audit Penuh Lokal (output diarahkan ke `.local/`, di-gitignore):**
   ```powershell
   gitleaks detect --source . --log-opts="--all" --redact --report-format json --report-path .local/gitleaks-full-history.json
   ```
   - Gunakan flag `--redact` agar nilai rahasia tidak tercetak ke stdout maupun file laporan.
   - Audit ulang seluruh entri di [`.gitleaksignore`](.gitleaksignore): setiap pengecualian wajib punya alasan terdokumentasi (hanya dummy test fixture, dilarang keras meng-ignore kredensial nyata!).
2. **SOP Jika Ditemukan Secret Pernah Ter-commit (Zero Excuse):**
   - **Langkah 1 — Asumsikan Terkompromi:** Segera rotasi kredensial di provider asalnya (Neon, Upstash, Cloudflare R2, Resend, TomTom, Laya, JWT) dalam `< 1 jam`. *Menghapus commit tanpa merotasi secret tidak menutup kebocoran!*
   - **Langkah 2 — Revoke & Audit Log:** Cabut token lama dan periksa log akses provider untuk aktivitas mencurigakan.
   - **Langkah 3 — Sanitasi Riwayat Git (Bila Repo Publik):** Jalankan `git filter-repo --replace-text` pada clone mirror terpisah, koordinasikan `force-push` dan re-clone seluruh kontributor, serta minta GitHub Support membersihkan cache commit bila perlu.
   - **Langkah 4 — Pencegahan:** Pastikan `pre-commit` hook (`gitleaks protect --staged`) aktif di laptop setiap kontributor.

---

## 4. Rencana Implementasi Bertahap di Branch `PunyaRei`

| Fase | Lingkup Perubahan | Target Uji & Verifikasi |
|---|---|---|
| **Fase 1A — Dual-Key JWT (`kid`)** | `backend/app/config.py`, `backend/app/auth/tokens.py` | Unit test baru: sign dengan `k2`, verifikasi token `k2` + token lama `k1` (`previous`) + token legacy tanpa `kid` + penolakan `kid` asing & `alg != HS256` |
| **Fase 1B — Tombstone Schema & Replay** | `backend/migrations/v2/013_pdp_tombstones_and_consent.sql`, `backend/app/auth/service.py`, `backend/scripts/ops/replay_tombstones.py` | Pytest simulasi: backup snapshot -> `DELETE /api/auth/me` -> restore snapshot lama -> jalankan `replay_tombstones.py` -> pastikan akun terhapus tidak hidup kembali |
| **Fase 1C — Backup R2 & Restore Drill CI** | `backend/scripts/ops/r2_ops_client.py`, `backend/scripts/ops/backup_postgres_r2.py`, `backend/scripts/ops/restore_drill.py`, `.github/workflows/db_backup_daily.yml`, `.github/workflows/db_restore_drill.yml` | Uji lokal terisolasi memakai container `postgis/postgis:16-3.5` + `httpx.MockTransport` untuk R2 + kunci `age` temporer; verifikasi perhitungan RTO/RPO |
| **Fase 1D — Secret Registry, SOPS, & Gitleaks Audit** | `config/secret_rotation_registry.json`, `.sops.yaml`, `.github/workflows/secret_rotation_reminder.yml`, audit `.gitleaksignore` | Jalankan `gitleaks detect --log-opts="--all" --redact` + unit test parser `secret_rotation_registry.json` |

Seluruh fase di atas wajib menjaga `<= 350 LOC` per berkas, McCabe `CC <= 20`, `ruff` + `mypy` + `bandit` hijau, dan **zero perubahan ke `main`** sampai seluruh implementasi selesai ditinjau.

