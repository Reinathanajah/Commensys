# OTHER_TECHNICAL2.md — Rancangan Kepatuhan Teknis UU PDP & Persetujuan Registrasi In-App

> **Branch Kerja:** `PunyaRei` (terisolasi dari `main` agar tidak mengganggu perombakan UI yang sedang dikerjakan rekan tim).  
> **Lingkup Dokumen:** Rancangan teknis kepatuhan **UU No. 27 Tahun 2022 tentang Pelindungan Data Pribadi (UU PDP)** secara end-to-end (RoPA, DPIA, hak subjek data termasuk `GET /api/auth/me/export` & keberatan AI Laya, jadwal retensi penuh, minimisasi pihak ketiga, transfer lintas negara, prosedur insiden 3×24 jam) serta implementasi **Notice Privasi Bahasa Indonesia & tombol/persetujuan registrasi `"I have read the Privacy Policy and Terms"`** yang tercatat permanen (versi + waktu).  
> **Keterkaitan Dokumen:** [`PRIVACY.md`](PRIVACY.md) · [`CONSTRAINT.md`](CONSTRAINT.md) · [`DESIGN.md`](DESIGN.md) · [`OTHER_TECHNICAL1.md`](OTHER_TECHNICAL1.md).

> [!WARNING]
> **Disclaimer Hukum:** Dokumen ini adalah **panduan teknis rekayasa sistem**, **bukan nasihat hukum**. Pasal, kewajiban administratif, dan tafsir regulasi spesifik — termasuk kewajiban penunjukan Pejabat Pelindungan Data Pribadi (DPO), format resmi DPIA, ambang & mekanisme pelaporan pelanggaran 3×24 jam ke Lembaga Pelindungan Data Pribadi, serta dasar hukum transfer data lintas negara — **wajib dikonfirmasi kepada konsultan hukum** sebelum peluncuran produksi penuh.

---

## 0. Temuan Sinkronisasi Awal dari Kode Saat Ini

Audit langsung terhadap kode produksi di `main` menemukan 3 celah konkret yang perlu segera diselaraskan pada branch `PunyaRei`:

1. **Inkonsistensi Cooldown Penghapusan Akun:** [`PRIVACY.md`](PRIVACY.md#L25) menyatakan cooldown email hapus akun **30 hari**, sedangkan [`backend/app/auth/accounts/deletion_cooldown.py`](backend/app/auth/accounts/deletion_cooldown.py#L13) memakai `SELF_DELETE_COOLDOWN_SECONDS = 7 * 86400` (**7 hari**). Kedua sumber wajib diselaraskan (rekomendasi: tetapkan **30 hari** atau jadikan satu konstanta + update `PRIVACY.md` agar identik).
2. **Egress Laya AI Belum Meredaksi PII Bebas:** [`build_systemone_state()`](backend/app/triage/laya_systemone_schema.py#L85-L116) mengirim `title`, `description`, `voice_transcript`, dan `location_name` mentah ke Laya AI; jika pelapor menulis nomor HP, email, atau NIK dalam narasi, teks tersebut ikut keluar dan masuk cache semantik.
3. **Registrasi Belum Mencatat Persetujuan Eksplisit:** [`POST /api/auth/register`](backend/app/routers/accounts/auth_session_router.py#L154-L187) dan [`AuthSignUpView`](lib/widgets/auth/auth_sign_up_view.dart) belum mewajibkan maupun menyimpan bukti persetujuan Privasi & Syarat Penggunaan (versi + timestamp UTC).

---

## 1. Peta Data Lengkap / Record of Processing Activities (RoPA)

Memperluas tabel awal di [`PRIVACY.md`](PRIVACY.md) agar mencakup seluruh pemrosesan lokasi, riwayat insiden, komunikasi, log, dan backup:

| # | Kategori Data & Tabel/Store | Sumber Data | Tujuan Pemrosesan | Dasar Pemrosesan (Teknis / UU PDP) | Retensi Target | Akses (RBAC) |
|---|---|---|---|---|---|---|
| 1 | **Identitas & Kredensial Akun** (`public.users`: `username`, `display_name`, `email`, `phone`, `bio`, `instagram`, `avatar_data`, `password_hash`) | Input langsung subjek data saat registrasi/edit profil | Autentikasi, identifikasi akun, koordinasi insiden | Persetujuan eksplisit (Pasal 20 ayat 2 huruf a) | Selama akun aktif; hapus segera via `DELETE /api/auth/me` | Pemilik akun + Admin terverifikasi (kontak bertanda unmask audit) |
| 2 | **Bukti Persetujuan Privasi & Ketentuan** (`public.user_consents` — baru) | Aksi eksplisit tombol/checkbox saat registrasi & pembaruan kebijakan | Akuntabilitas pembuktian persetujuan (versi & waktu) | Kewajiban hukum & pembuktian persetujuan | Selama akun aktif + 1 tahun pasca-hapus (hanya `user_id` terpseudonimisasi/hash) | Pemilik akun (via export) + Admin audit |
| 3 | **Lokasi Presisi & Kasar** (`incidents.lat/lng/geom`, `COARSE_DECIMALS=3`, `presence_sessions`, `responder_locations`) | GPS perangkat (dengan izin OS) atau pin manual peta | Broadcast radius `5 km` (kasar ~111m), klaster DBSCAN `150m/30m`, navigasi OSRM pasca-accept | Persetujuan eksplisit & perlindungan kepentingan vital darurat | Heartbeat aktif: TTL 60 dtk (Redis); riwayat posisi relawan: **24 jam** pasca-tiket selesai; koordinat presisi insiden: di-coarse setelah **90 hari** | Pra-accept: hanya koordinat kasar; Pasca-accept: relawan penerima + Admin |
| 4 | **Riwayat Insiden & SOS** (`public.incidents`, `sos_idempotency`, `assignment_offers`) | Aksi SOS / kirim laporan oleh pelapor | Tanggapan darurat komunitas, triase AI Laya, pelacakan status | Kepentingan vital & persetujuan eksplisit | Aktif penuh **90 hari** pasca-terminal (`resolved`/`cancelled`); setelah 90 hari PII pelapor dianonimisasi; arsip agregat maks **365 hari** | Pelapor, relawan terkait, Admin CAD |
| 5 | **Media Lampiran** (`public.media_blobs` + Cloudflare R2 `media/*`) | Kamera/mikrofon perangkat pelapor | Bukti situasional insiden & pengayaan konteks triase | Persetujuan eksplisit saat unggah | **168 jam (7 hari)** setelah tiket terminal (`MEDIA_RETENTION_HOURS=168`, `[LIVE]`) | Hanya RBAC terautentikasi / tiket bertanda 60 dtk (`/api/media/ticket`) |
| 6 | **Survei & Preferensi Relawan** (`public.user_surveys`, `user_blocks`, `user_mutes`) | Input opt-in relawan di profil/pengaturan | Pencocokan insiden relevan & kontrol privasi interaksi | Persetujuan opt-in eksplisit | Selama akun aktif; terhapus bersama akun | Pemilik akun + sistem pencocokan |
| 7 | **Panggilan In-App WebRTC** (`call_signals`, metadata `incident_participants`) | Sinyal SDP/ICE sesi panggilan | Koordinasi suara/video in-app tanpa mengekspos nomor telepon pribadi | Persetujuan eksplisit saat melakukan/menerima panggilan | Sinyal WebRTC dihapus otomatis **24 jam** pasca-panggilan; audio/video tidak direkam | Hanya dua pihak peserta panggilan |
| 8 | **Moderasi Akun** (`public.reported_accounts`) | Laporan penyalahgunaan dari pengguna | Peninjauan penyalahgunaan & keselamatan komunitas | Kepentingan sah keamanan platform | **180 hari** setelah laporan ditutup/diarsipkan | Admin CAD terverifikasi |
| 9 | **Audit Log & Telemetri Keamanan** (`public.audit_log`, `admin_devices`, IP/fingerprint) | Event sistem otomatis (login, unmask kontak, moderasi, perubahan kebijakan) | Akuntabilitas anti-tamper (*hash-chain*) & investigasi insiden keamanan | Kepentingan sah keamanan & kewajiban akuntabilitas | Hot DB: `AUDIT_ARCHIVE_DAYS` (7 hari); arsip NDJSON cold: **365 hari** (tanpa token/password mentah) | Append-only; baca khusus Admin |
| 10 | **Backup Terenkripsi & Tombstone** (R2 `backups/postgres/*.dump.age`, `deletion_tombstones`) | Job backup harian otomatis & event hapus akun | Pemulihan bencana (DR) & pencegahan kebangkitan akun terhapus | Kepentingan sah ketahanan sistem & kepatuhan penghapusan | Backup R2: 7d harian / 28d mingguan / **maks 90d bulanan**; tombstone: **120 hari** (melampaui umur backup terlama 90 hari) | Terenkripsi `age`; akses hanya environment `backup-drill` / DR offline |

---

## 2. Data Protection Impact Assessment (DPIA)

Pemrosesan pada Commensys berpotensi masuk kategori **risiko tinggi** (UU PDP Pasal 34) karena melibatkan: (a) **pelacakan lokasi** pelapor dan relawan secara sistematis, (b) informasi **keselamatan/medis** dalam laporan SOS, dan (c) **keputusan/prioritisasi otomatis oleh AI (Laya)**.

### Matriks Penilaian Risiko & Mitigasi Teknis

| ID | Skenario Risiko | Dampak | Kemungkinan | Mitigasi Teknis Saat Ini (`[LIVE]`) | Mitigasi Tambahan (`[PLANNED — PunyaRei]`) |
|---|---|---|---|---|---|
| **R1** | Pengintaian lokasi pelapor oleh relawan yang tidak menerima tugas | Tinggi | Sedang | `COARSE_DECIMALS=3` (~111m) pada broadcast & antrean pra-accept; koordinat presisi hanya dibuka pasca-accept | Anonimisasi koordinat presisi insiden terminal `> 90 hari` ke grid kasar |
| **R2** | Salah klasifikasi/urgensi oleh Laya AI menunda respons darurat medis/kebakaran | Kritis | Sedang | Laya bersifat non-blocking (`< 15ms` tanda terima `201`), tidak menimpa `category` pelapor, tidak memblokir klaim relawan | Endpoint keberatan/review manusia `POST /api/incidents/{id}/triage-appeal` + badge prioritas review di Admin CAD |
| **R3** | Kebocoran PII bebas (HP/NIK/email) ke server AI Laya atau vendor routing | Tinggi | Tinggi | Laya tidak menerima field akun (`phone`/`email`/`user_id`) | Lapisan `redact_pii_for_egress()` sebelum Laya & cache semantik; koordinat TomTom dibulatkan ke 4 desimal |
| **R4** | Kebangkitan (*resurrection*) akun yang sudah dihapus setelah restore backup Postgres | Tinggi | Sedang | Belum ada replay tombstone | External R2 Tombstone Ledger + `replay_tombstones.py` wajib pada setiap restore ([`OTHER_TECHNICAL1.md`](OTHER_TECHNICAL1.md)) |
| **R5** | Penyalahgunaan akses nomor telepon pelapor oleh operator nakal | Tinggi | Rendah | Unmask kontak dicatat di `audit_log` hash-chain + notifikasi WS `incident.contact_unmasked` + panggilan in-app tanpa buka nomor | Alert anomali frekuensi unmask & review berkala audit log |
| **R6** | Eksfiltrasi foto/video/suara sensitif pelapor | Tinggi | Rendah | Private R2 bucket + signed ticket 60 dtk + GC 168 jam | Isolasi kredensial R2 media vs backup + audit akses media |
| **R7** | Registrasi tanpa bukti persetujuan privasi yang dapat diaudit | Sedang | Tinggi | Belum tercatat di DB | Checkbox wajib `"I have read the Privacy Policy and Terms"` + `public.user_consents` + validasi backend `422` |

---

## 3. Hak Subjek Data (Data Subject Rights)

### 3.1 Hak Penghapusan (`DELETE /api/auth/me`) — `[LIVE + HARDENING]`
- Sudah tersedia di [`auth_profile_router.py`](backend/app/routers/auth_profile_router.py#L194) dengan purge sesi Redis (`purge_user_redis_footprint`), penjagaan *last-admin invariant*, dan email konfirmasi hapus akun.
- **Hardening di `PunyaRei`:**
  1. Integrasi penulisan `public.deletion_tombstones` + R2 tombstone ledger ([`OTHER_TECHNICAL1.md`](OTHER_TECHNICAL1.md)).
  2. Penyelarasan durasi cooldown antara [`deletion_cooldown.py`](backend/app/auth/accounts/deletion_cooldown.py) dan [`PRIVACY.md`](PRIVACY.md).

### 3.2 Hak Akses & Portabilitas Data (`GET /api/auth/me/export`) — `[PLANNED]`
- **Endpoint:** `GET /api/auth/me/export` (Bearer JWT wajib, rate-limit `3 permintaan / 24 jam` per `user_id`, header `Content-Disposition: attachment; filename="commensys-data-export-<YYYYMMDD>.json"`, `Cache-Control: no-store`).
- **Modul Baru:**
  - `backend/app/auth/accounts/data_export.py` (`<= 220 LOC`) — agregator murni baca-saja dari `StateStore`.
  - `backend/app/routers/accounts/privacy_rights_router.py` (`<= 220 LOC`) — menaungi `GET /api/auth/me/export`, `GET /api/legal/current`, dan `POST /api/incidents/{id}/triage-appeal`.
- **Struktur Payload JSON Portabel (Strict PII Boundary):**
  ```json
  {
    "schema_version": "1.0",
    "exported_at_utc": "2026-11-25T06:00:00Z",
    "account": {
      "id": "usr_...",
      "username": "...",
      "display_name": "...",
      "email": "...",
      "phone": "...",
      "role": "reporter",
      "created_at": "..."
    },
    "consents": [
      {
        "consent_type": "privacy_and_terms",
        "privacy_policy_version": "2026-11-v1",
        "terms_version": "2026-11-v1",
        "accepted_at": "..."
      }
    ],
    "volunteer_survey": {},
    "incidents_reported": [],
    "volunteer_assignments": [],
    "notifications": [],
    "media_metadata": []
  }
  ```
- **Invarian Keamanan Export:**
  - **DILARANG** menyertakan `password_hash`, riwayat hash password, token/JTI, maupun PII milik pengguna lain (mis. data kontak pelapor lain pada insiden yang pernah diklaim sebagai relawan).
  - Setiap ekspor dicatat pada `public.audit_log` (`action="auth_data_exported"`).

### 3.3 Hak Keberatan atas Pemrosesan Otomatis Laya AI — `[PLANNED]`
- **Prinsip:** Sesuai semangat UU PDP Pasal 10, subjek data berhak mengajukan peninjauan manusia atas hasil klasifikasi/urgensi otomatis oleh Laya AI.
- **Endpoint:** `POST /api/incidents/{incident_id}/triage-appeal`
  - **Otorisasi:** Hanya pemilik insiden (`reporter_ref == actor.id`) atau relawan yang sedang ditugaskan (`assigned_volunteer_id == actor.id`).
  - **Body:** `{"reason": "Kategori kebakaran, bukan fasilitas", "requested_category": "fire"}` (validasi panjang 5–300 karakter).
  - **Efek:**
    - Mengubah flag pada insiden: `triage_appeal_status = "requested"`, `triage_appeal_reason`, `triage_appeal_at`.
    - Memancarkan event WS `incident.triage_appeal_requested` ke Admin CAD sehingga operator manusia meninjau dan memutuskan melalui mekanisme koreksi/override HITL yang sudah ada.
    - Mencatat ke `public.audit_log` (`action="triage_human_review_requested"`).

---

## 4. Jadwal Retensi Lengkap & Otomatisasi Pembersihan

Melengkapi `MEDIA_RETENTION_HOURS=168` yang sudah aktif di [`backend/app/media/retention.py`](backend/app/media/retention.py):

| Data | Konfigurasi Env (`config.py`) | Nilai Default | Aksi Saat Kedaluwarsa |
|---|---|---|---|
| Media insiden terminal | `MEDIA_RETENTION_HOURS` (`[LIVE]`) | `168` (7 hari) | Hapus objek R2 + baris `media_blobs` |
| Sinyal panggilan WebRTC | `CALL_SIGNAL_RETENTION_HOURS` (`[PLANNED]`) | `24` (1 hari) | Hard delete baris `call_signals` |
| Lokasi presisi relawan pasca-selesai | `RESPONDER_LOCATION_RETENTION_HOURS` (`[PLANNED]`) | `24` (1 hari) | Hapus jejak koordinat presisi pasca-`resolved`/`cancelled` |
| PII pada baris insiden terminal | `INCIDENT_PII_ANONYMIZE_DAYS` (`[PLANNED]`) | `90` hari | Ganti `reporter_name` -> `"Anonim"`, hapus `reporter_phone`/`reporter_email`, bulatkan `lat`/`lng`/`geom` ke `COARSE_DECIMALS=3`, pertahankan statistik agregat |
| Arsip audit log cold | `AUDIT_RETENTION_DAYS` (`[PLANNED]`) | `365` hari | Rotasi & hapus file arsip NDJSON `> 365 hari` |
| Backup Postgres di R2 | `BACKUP_MAX_RETENTION_DAYS` (`[PLANNED]`) | `90` hari | Hapus `.dump.age` & manifest `> 90 hari` |
| Tombstone hapus akun | `TOMBSTONE_RETENTION_DAYS` (`[PLANNED]`) | `120` hari | Hapus tombstone `> 120 hari` (selalu lebih panjang dari `BACKUP_MAX_RETENTION_DAYS=90` agar tidak ada celah *resurrection*) |

Pembersihan dijalankan secara berkala dan non-blocking oleh `backend/app/workflow/retention_sweeper.py` (`<= 220 LOC`) yang dipanggil bersama siklus maintenance sweeper (dengan *advisory lock* / Redis lock agar hanya 1 worker mengeksekusi per interval).

---

## 5. Minimisasi Data ke Pihak Ketiga & Redaksi PII Egress

Audit kode aktual untuk seluruh aliran data keluar:

### 5.1 Laya AI ([`laya_systemone_schema.py`](backend/app/triage/laya_systemone_schema.py))
- **Celah Saat Ini:** Teks narasi bebas (`title`, `description`, `voice_transcript`, `location_name`) dikirim langsung tanpa redaksi pola PII.
- **Rancangan (`backend/app/triage/pii_redactor.py`, `<= 150 LOC`):**
  - Terapkan `redact_pii_for_egress(text: str) -> str` sebelum membangun `state` di `build_systemone_state()`:
    - Nomor telepon Indonesia/internasional (`+62...`, `08...`, `628...`) -> `[PHONE]`
    - Alamat email -> `[EMAIL]`
    - Deretan 16 digit (NIK / nomor kartu) -> `[ID_NUM]`
    - Handle media sosial (`@username`) -> `[HANDLE]`
  - Batasi `location_name` yang dikirim ke Laya hanya sampai tingkat area/kecamatan/kota (potong detail nomor rumah/RT/RW bila terdeteksi).
  - Karena redaksi dilakukan **sebelum** `build_semantic_cache_key()`, kunci cache Redis pun bersih dari PII dan *cache hit rate* meningkat.

### 5.2 Resend ([`email_mailer.py`](backend/app/auth/email_mailer.py))
- **Status Saat Ini:** Hanya mengirim `from`, `to`, `subject`, body OTP/reset/hapus akun, dan tag `service`/`purpose`. Sudah cukup minimal.
- **Penguatan:**
  - Pastikan body email **tidak pernah** memuat isi laporan insiden, lokasi, atau nomor telepon.
  - Pada `_EMAIL_OUTBOX` non-dev / log warning, jangan mencetak email mentah lengkap (`mask_email("a***@domain")`) dan jangan mencatat `otp_code` atau `magic_link` ke log produksi.

### 5.3 TomTom ([`tomtom_client.py`](backend/app/routing/tomtom_client.py)) & Geocoder Eksternal
- **Status Saat Ini:** `fetch_tomtom_route()` mengirim koordinat 6 desimal (`~0.11 m`) hanya untuk profil `driving`/`motorcycle` pasca-accept.
- **Penguatan:**
  - Bulatkan koordinat ke **4 desimal (`~11 m`)** pada URL request TomTom (`{o_lat:.4f},{o_lng:.4f}:{d_lat:.4f},{d_lng:.4f}` — cukup presisi untuk snapping ruas jalan tanpa menyingkap posisi ruangan/pintu tepat).
  - Pastikan **zero** `user_id`, `incident_id`, atau header identifikasi pengguna dikirim ke TomTom, LocationIQ, Geoapify, maupun Nominatim.
  - Pertahankan OSRM lokal (`:5000–:5002`) sebagai penyedia rute primer; TomTom bersifat opsional hanya untuk rasio trafik.

---

## 6. Inventaris Transfer Data Lintas Negara (Cross-Border)

| Vendor / Layanan | Peran di Commensys | Perkiraan Region Server | Data yang Melintas | Mitigasi Teknis | Tindak Lanjut Hukum (Konfirmasi Counsel) |
|---|---|---|---|---|---|
| **Neon** (PostgreSQL) | DB Cloud utama (jika tidak self-host Ubuntu ID) | Singapura (`ap-southeast-1`) / AWS US-EU sesuai proyek Neon | Seluruh tabel operasional | TLS `sslmode=require`, role least-privilege, enkripsi at-rest | Pilih region terdekat (Singapura) + tandatangani DPA Neon; catat dasar transfer UU PDP Pasal 56 |
| **Cloudflare R2** | Object storage media & backup terenkripsi | Asia-Pacific (`APAC`) / Automatic | Media terautentikasi (TTL 168h) & backup terenkripsi `age` | Bucket privat, enkripsi `age` sisi-klien untuk backup & tombstone | Set jurisdiction/location hint `APAC` + DPA Cloudflare |
| **Resend** | Pengiriman email OTP & reset sandi | US / EU (sesuai konfigurasi Resend) | Alamat email + kode OTP / tautan reset | Zero data insiden/lokasi; TTL OTP 60 dtk | Verifikasi DPA Resend & jelaskan di Notice Privasi |
| **TomTom** | Kalibrasi trafik rute opsional | Global / EU | Pasangan koordinat 4-desimal (anonim, tanpa ID user) | Tanpa pengenal akun/insiden; OSRM lokal tetap utama | Evaluasi apakah koordinat anonim termasuk PII di yurisdiksi terkait |
| **Laya AI** | Klasifikasi triase insiden | Self-hosted Ubuntu bare-metal (`127.0.0.1`) | Teks insiden teredaksi PII | Loopback lokal (`DEPLOY_FLOW.md`), redaksi PII egress | Tetap self-hosted lokal agar nol transfer lintas negara untuk teks insiden |

---

## 7. Prosedur Insiden Kebocoran Data (Data Breach Runbook — Target <= 3×24 Jam)

Mengacu pada kewajiban pemberitahuan tertulis pelanggaran pelindungan data pribadi (UU PDP Pasal 46, batas **3×24 jam** sejak insiden diketahui):

### 7.1 Struktur PIC & Linimasa Respons
| Peran | Penanggung Jawab (Diisi Pra-Go-Live) | Tugas Utama |
|---|---|---|
| **Incident Commander (IC)** | Maintainer Utama / Lead Engineer | Kontainment teknis, rotasi secret darurat (`OTHER_TECHNICAL1.md`), pengumpulan bukti forensik |
| **Privacy / Legal Liaison** | Pemilik Proyek / Konsultan Hukum / DPO (bila ditunjuk) | Evaluasi ambang pelaporan, persetujuan naskah notifikasi ke pengguna & regulator |
| **Comms Owner** | Operator Admin | Pengiriman notifikasi ke pengguna terdampak & publikasi status |

- **T+0 s.d. T+2 jam (Deteksi & Kontainment):** Isolasi layanan/kunci yang bocor, rotasi darurat secret terkait (JWT tanpa `previous_key`, DB password, R2 keys), ekspor salinan `public.audit_log` untuk forensik.
- **T+2 s.d. T+24 jam (Asesmen Dampak):** Identifikasi jenis data yang terpapar, rentang waktu, jumlah subjek data terdampak, dan apakah data dalam keadaan terenkripsi.
- **<= T+72 jam (3×24 jam — Notifikasi Wajib):** Kirim pemberitahuan tertulis ke **pengguna terdampak** (email via Resend + notifikasi in-app) dan laporan resmi ke **Lembaga Pelindungan Data Pribadi / otoritas berwenang**.
- **T+7 hari (Post-Mortem):** Tulis laporan akar masalah & perbaikan permanen.

### 7.2 Templat A — Notifikasi ke Pengguna Terdampak (Bahasa Indonesia)
```text
Subjek: Pemberitahuan Penting Terkait Keamanan Data Akun Commensys Anda

Yth. [Nama Pengguna],

Kami memberitahukan bahwa pada [Tanggal & Jam WIB], tim keamanan Commensys mendeteksi
insiden keamanan yang berdampak pada sebagian data pada sistem kami.

1. Data Pribadi yang Terdampak:
   [Sebutkan secara spesifik, mis.: alamat email dan nama tampilan. Tegaskan data apa
   yang TIDAK terdampak, mis.: kata sandi scrypt tidak terpapar / media tidak terdampak.]
2. Waktu dan Kronologi Singkat Kejadian:
   [Ringkasan faktual kapan terjadi dan kapan dihentikan.]
3. Langkah Penanganan yang Telah Kami Lakukan:
   - Menghentikan akses tidak sah pada [Jam WIB].
   - Mencabut seluruh sesi aktif dan merotasi kunci keamanan sistem.
   - Melaporkan kejadian ini kepada otoritas pelindungan data terkait.
4. Langkah yang Disarankan untuk Anda:
   - Segera ganti kata sandi akun Commensys Anda (dan layanan lain jika memakai sandi sama).
   - Waspadai pesan phishing yang mengatasnamakan Commensys.

Pertanyaan lebih lanjut dapat dikirimkan ke [privacy@commensys.my.id] dengan referensi
insiden #[INCIDENT-SEC-ID].

Hormat kami,
Tim Keamanan & Privasi Commensys
```

### 7.3 Templat B — Laporan ke Regulator / Lembaga Pelindungan Data Pribadi
```text
LAPORAN PEMBERITAHUAN INSIDEN KEGAGALAN PELINDUNGAN DATA PRIBADI
Nomor Referensi : [INCIDENT-SEC-YYYYMMDD-01]
Tanggal Laporan : [Tanggal & Jam WIB] (dalam <= 3x24 jam sejak deteksi pada [Waktu Deteksi])
Pengendali Data : Commensys ([Nama Entitas / Penanggung Jawab], [Kontak PIC])

1. Ringkasan Insiden & Waktu Kejadian (terjadi / terdeteksi / terkendali).
2. Kategori Data Pribadi Terdampak & Estimasi Jumlah Subjek Data.
3. Status Pengamanan Data (apakah terenkripsi, ter-hash scrypt, atau plaintext).
4. Akar Penyebab Sementara & Risiko terhadap Subjek Data.
5. Tindakan Kontainment, Mitigasi, & Pemulihan yang Telah/Sedang Dilakukan.
6. Rencana & Waktu Pemberitahuan kepada Subjek Data Terdampak.
7. Kontak Penanggung Jawab (PIC) untuk koordinasi lanjutan.
```

---

## 8. Fitur Registrasi: Notice Privasi In-App & `"I have read the Privacy Policy and Terms"`

Bagian ini merancang fitur registrasi yang diminta secara utuh dari UI Flutter sampai persistensi PostgreSQL, dengan **isolasi modul UI yang ketat** agar mudah digabungkan (*merge*) dengan perombakan desain rekan tim di `main`.

### 8.1 Alur End-to-End Persetujuan Registrasi

```mermaid
sequenceDiagram
    participant U as Pengguna (Flutter Sign Up)
    participant UI as AuthSignUpView + ConsentRow
    participant API as POST /api/auth/register
    participant OTP as POST /api/auth/verify-otp
    participant PG as PostgreSQL (users + user_consents)

    U->>UI: Isi nama, HP, email, sandi
    U->>UI: Tap "Privacy Policy" / "Terms"
    UI->>U: Tampilkan Modal Notice Privasi & Syarat (Bahasa Indonesia + versi)
    U->>UI: Centang / tap "I have read the Privacy Policy and Terms"
    UI->>API: POST /api/auth/register (+ accepted_privacy_terms=true, privacy_policy_version, terms_version, consent_locale="id")
    API->>API: Validasi wajib accepted_privacy_terms==true & versi aktif (jika tidak -> HTTP 422)
    API->>UI: 201 OTP Challenge (simpan consent di PendingRegistration)
    U->>OTP: Verifikasi OTP 6 digit
    OTP->>PG: Transaksi atomik: INSERT users + INSERT user_consents + INSERT audit_log
    OTP->>U: 200 Access Token + sesi aktif
```

### 8.2 Kontrak Database & Migrasi (`backend/migrations/v2/013_pdp_tombstones_and_consent.sql`)
```sql
CREATE TABLE IF NOT EXISTS public.user_consents (
    id                      TEXT PRIMARY KEY,
    user_id                 TEXT NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    consent_type            TEXT NOT NULL DEFAULT 'privacy_and_terms',
    privacy_policy_version  TEXT NOT NULL,
    terms_version           TEXT NOT NULL,
    accepted                BOOLEAN NOT NULL DEFAULT TRUE,
    accepted_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    locale                  TEXT NOT NULL DEFAULT 'id',
    surface                 TEXT NOT NULL DEFAULT 'flutter_app',
    ip_sha256               TEXT NULL
);
CREATE INDEX IF NOT EXISTS idx_user_consents_user_id
    ON public.user_consents (user_id, accepted_at DESC);
```
- **Konstanta Versi Kanonik (`backend/app/auth/legal_versions.py`, `<= 120 LOC`):**
  - `CURRENT_PRIVACY_POLICY_VERSION = "2026-11-v1"`
  - `CURRENT_TERMS_VERSION = "2026-11-v1"`
  - Berisi teks ringkas & terstruktur Kebijakan Privasi UU PDP + Syarat Penggunaan Bahasa Indonesia (termasuk pernyataan tegas Non-112 charter dari `CONSTRAINT.md`) yang disajikan via `GET /api/legal/current`.

### 8.3 Kontrak API Backend
1. **`GET /api/legal/current` (Publik, Cacheable 1 jam):**
   - Mengembalikan `privacy_policy_version`, `terms_version`, `effective_date`, `summary_points_id` (ringkasan poin inti UU PDP: data yang dikumpulkan, lokasi kasar `5 km`, triase Laya AI, retensi media 168 jam, hak hapus & ekspor data, kontak privasi), serta `privacy_sections_id` dan `terms_sections_id`.
2. **`POST /api/auth/register` (`RegisterRequest` di [`backend/app/schema_models/auth.py`](backend/app/schema_models/auth.py#L53)):**
   - Field tambahan:
     - `accepted_privacy_terms: bool` (WAJIB `True`; jika `False`/tidak dikirim -> `422` dengan pesan `"Anda wajib membaca dan menyetujui Kebijakan Privasi dan Ketentuan Penggunaan sebelum mendaftar."`)
     - `privacy_policy_version: str` (wajib cocok dengan `CURRENT_PRIVACY_POLICY_VERSION` atau tidak kosong)
     - `terms_version: str` (wajib cocok dengan `CURRENT_TERMS_VERSION` atau tidak kosong)
     - `consent_locale: str = "id"`
     - `consent_surface: str = "flutter_app"`
   - Pada [`PendingRegistration`](backend/app/auth/accounts/registration.py), simpan snapshot persetujuan (`accepted_at`, `privacy_policy_version`, `terms_version`, `ip_sha256`, `surface`).
   - Saat [`AuthService.verify_otp()`](backend/app/auth/service.py#L142-L166) berhasil membuat user baru: simpan record `user_consents` ke PostgreSQL/SQLite store dan catat `audit_service.record_security_event(action="auth_consent_recorded", ...)`.

### 8.4 Desain UI/UX Flutter (Modular & Ramah Redesign Rekan Tim)

Agar tidak bertabrakan dengan perombakan visual di `main`, seluruh UI persetujuan dibuat sebagai **komponen leaf terpisah** yang hanya disisipkan 1 baris di [`AuthSignUpView`](lib/widgets/auth/auth_sign_up_view.dart) (antara `AuthSignUpFields` dan `AuthActionButton`):

1. **Widget 1 — `lib/widgets/auth/sign_up/auth_privacy_consent_row.dart` (`<= 140 LOC`):**
   - Menampilkan kontrol interaktif yang jelas (target sentuh minimum `44×44 px`, kontras WCAG AA `>= 4.5:1`, dukungan `Semantics` & keyboard):
     - Checkbox/tombol toggle + label teks: **"I have read the Privacy Policy and Terms"** dengan bagian **"Privacy Policy"** dan **"Terms"** dapat diketuk (*tappable inline link*) untuk membuka modal teks Bahasa Indonesia.
     - Keterangan singkat Bahasa Indonesia 1 baris di bawahnya: `"Wajib disetujui sesuai pelindungan data pribadi (UU PDP)."`
   - **Perilaku Tombol `Sign Up`:**
     - Jika pengguna belum mencentang persetujuan, tombol `Sign Up` menuntun pengguna dengan feedback validasi eksplisit (atau disabled state yang jelas secara visual & aksesibel) — mencegah request sia-sia ke server.
2. **Widget 2 — `lib/widgets/auth/sign_up/privacy_terms_modal_sheet.dart` (`<= 220 LOC`):**
   - Bottom sheet / dialog responsif (mobile & desktop) dengan 2 tab: **Kebijakan Privasi (UU PDP)** dan **Ketentuan Penggunaan**.
   - Memuat versi terkini dari `GET /api/legal/current` (dengan fallback teks kanonik lokal versi `2026-11-v1` bila offline saat membuka modal agar tidak pernah kosong).
   - Menampilkan nomor versi (`Versi 2026-11-v1`), poin ringkas RoPA/lokasi `5 km`/Laya AI/retensi 168 jam/hak hapus & ekspor/disclaimer Non-112, dan tombol utama **"Saya Telah Membaca & Setuju"** yang otomatis menandai checkbox menjadi `true` dan menutup modal.
3. **Wiring State (`AuthScreenController` & `auth_actions.dart`):**
   - Tambah state boolean `_acceptedPrivacyTerms = false` (direset saat pindah akun/keluar form) + `privacyPolicyVersion` & `termsVersion`.
   - Teruskan ke [`performSignUpWithMeta()`](lib/screens/auth/auth_actions.dart#L80) -> `AuthSessionService.register()` -> `ApiClient.register()`.
   - Tampilkan pula tautan baca-ulang Kebijakan Privasi & tombol **"Unduh Data Saya (JSON)"** (`GET /api/auth/me/export`) di menu Pengaturan Akun pada fase lanjutan.

---

## 9. Urutan Eksekusi Aman di Branch `PunyaRei` (Minim Konflik Merge dengan `main`)

Karena rekan tim sedang merombak desain UI pada `main`, implementasi di `PunyaRei` disusun **Backend-First, UI-Leaf-Last**:

| Tahap | Cakupan | Risiko Konflik dengan Redesign UI |
|---|---|---|
| **Tahap 1 — Migrasi & Kontrak Data** | `v2/013_pdp_tombstones_and_consent.sql`, `legal_versions.py`, sinkronisasi cooldown 30 hari, `RegisterRequest` + `user_consents` | **Nol** (murni backend/SQL) |
| **Tahap 2 — Hak Subjek Data & Retensi** | `GET /api/legal/current`, `GET /api/auth/me/export`, `POST /api/incidents/{id}/triage-appeal`, `retention_sweeper.py` | **Nol** (murni backend) |
| **Tahap 3 — Minimisasi Pihak Ketiga** | `pii_redactor.py` untuk Laya AI, 4-desimal TomTom, masking log email Resend | **Nol** (murni backend) |
| **Tahap 4 — Dokumentasi Publik & Governance** | Perbarui [`PRIVACY.md`](PRIVACY.md) dengan RoPA lengkap, jadwal retensi, & transfer lintas negara; siapkan `RUNBOOK.md` & draf DPIA | **Sangat rendah** |
| **Tahap 5 — Widget Consent Flutter** | `auth_privacy_consent_row.dart`, `privacy_terms_modal_sheet.dart`, wiring minimal di `AuthSignUpView`, `AuthScreenController`, `auth_actions.dart` | **Rendah** (terisolasi di 2 file widget baru; mudah disesuaikan token warna/font setelah redesign selesai) |

Setiap tahap wajib ditutup dengan verifikasi penuh lokal (`clean_pycache.py`, `ruff`, `mypy`, `bandit`, `pytest` termasuk `test_mccabe_complexity.py`, `node --test`, `flutter analyze`, `flutter test`).
