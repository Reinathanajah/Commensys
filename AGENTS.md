# AGENTS.md — COMMENSYS DYNAMIC ENTRYPOINT & ONE-SHOT PROTOCOL

> **Tujuan:** Dokumen ini adalah **pintu masuk wajib** untuk setiap prompt pada repositori **Commensys**. Agen **DILARANG** mengedit kode sebelum membaca [`CONSTRAINT.md`](CONSTRAINT.md) dan menelusuri rantai `.md` aktif terkait sesuai domain prompt (serta wajib memadukan skill lokal **`antislop`** dan **`modern-web-guidance`** per [`DESIGN.md`](DESIGN.md) pada seluruh tugas UI/UX, Web, & kode terkait).  
> **Standar Eksekusi:** ONE-SHOT COMPLETION · RECURSIVE MD READING · COHESIVE MODULARITY (`<= 350 LOC`, ZERO LINE-CRAMMING) · BUG ISOLATION · ZERO REGRESSION · ANTISLOP + MODERN WEB GUIDANCE.

---

## 1. Protokol Pembacaan MD Aktif & Peta Domain

Repositori menjaga struktur dokumentasi ramping berbasis domain (tanpa hitungan manual yang rentan drift), ditambah skill lokal `antislop` & `modern-web-guidance` (`.agents/skills/`, gitignored). Saat menerima prompt baru, baca secara berurutan sesuai domain:

1. **Akar Kebenaran (Selalu Wajib Dibaca Pertama):**
   - [`AGENTS.md`](AGENTS.md) (dokumen ini — pintu masuk & protokol verifikasi)
   - [`CONSTRAINT.md`](CONSTRAINT.md) (batasan arsitektur mutlak, kemurnian permukaan, kohesi `<= 350 LOC` & anti-line-cramming, `<= 20` file/folder, `.pycache/`, secret hygiene, broadcast `5 km`, persistensi data cloud/injeksi tanpa shortcut/mock/shallow surface, anti-slop, & gerbang uji)
   - [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) (konsolidasi tunggal seluruh kontrak lintas-permukaan: non-112 charter, auth `scrypt$`/JIT/`DELETE /api/auth/me`, idempotensi SOS/R2/retention `168h`, koordinat `COARSE_DECIMALS=3`, DBSCAN `150m/30m`, CLI `:1880` AES-256-GCM, 19 tabel PostgreSQL `000`–`v2/012`, Redis keyspace/9 invariant, protokol Laya `/v1/systemone` & media non-blocking, serta backlog aktif FASE 1–3)
   - [`DESIGN.md`](DESIGN.md) *(wajib dibaca sebelum mengubah UI/UX Flutter `lib/`, Android Widget, atau web non-CLI — menyatukan protokol `antislop` + `modern-web-guidance`, penjagaan kontrak MVC-ke-backend nol regresi, sistem visual, inventaris layar, & spesifikasi Pinched-Pipe Widget)*
   - [`DEPLOY_FLOW.md`](DEPLOY_FLOW.md) *(baca saat prompt menyentuh deployment server Ubuntu/hybrid cloud, `.env` produksi, `commensys.my.id`, Cloudflare/Tunnel, Postgres/PostGIS, R2, Redis, Laya, OSRM, atau Resend OTP)*

2. **Routing Rekursif Berdasarkan Domain Prompt:**

| Domain Prompt | Dokumen Wajib Dibaca | Target Kode Utama |
|---|---|---|
| **UI/UX Client (Flutter App & Android Widget — Kecuali Admin CLI)** | [`DESIGN.md`](DESIGN.md) · [`CONSTRAINT.md`](CONSTRAINT.md) · `.agents/skills/antislop*/SKILL.md` · `.agents/skills/modern-web-guidance/SKILL.md` | `lib/theme/`, `lib/shell/`, `lib/screens/`, `lib/widgets/`, `lib/screens/phone_dummy/`, `lib/widgets/home_widget/`, `android/.../widget/`, `tokens.json` *(Admin CLI `:1880` dikecualikan)* |
| **Auth, OTP, Profile, Role, Multi-Admin, Last-Admin Guard** | [`CONSTRAINT.md`](CONSTRAINT.md) · [`INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) · [`DESIGN.md`](DESIGN.md) | `backend/app/auth/`, `backend/app/routers/accounts/`, `lib/screens/auth/`, `lib/widgets/auth/`, `lib/widgets/profile/` |
| **Reporter, SOS, Media Foto/Suara/Video, Cloudflare R2, Retention, Alerts Feed** | [`INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) · [`CONSTRAINT.md`](CONSTRAINT.md) · [`DESIGN.md`](DESIGN.md) | `backend/app/routers/incidents/`, `backend/app/media/`, `lib/screens/sos/`, `lib/screens/report/`, `lib/screens/alerts/` |
| **Relawan App Alerts/Map, Broadcast Radius `5 km`, Geocoder & OSRM Routing** | [`INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) · [`CONSTRAINT.md`](CONSTRAINT.md) · [`DESIGN.md`](DESIGN.md) | `backend/app/realtime/`, `backend/app/routers/incidents/volunteer_router.py`, `backend/app/routing/`, `lib/screens/alerts/`, `lib/screens/map/` |
| **Admin Web CAD & Distributable CLI (`:1880`)** | [`tools/README.md`](tools/README.md) · [`INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) · [`CONSTRAINT.md`](CONSTRAINT.md) | `tools/commencys_admin_cli.mjs`, `tools/admin_cli/`, `web/src/cad/`, `backend/app/admin/` *(dikecualikan dari overhaul UI/UX klien)* |
| **Laya AI Non-Blocking, Media Context, Sweeper, & DBSCAN** | [`INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) · [`CONSTRAINT.md`](CONSTRAINT.md) | `backend/app/triage/`, `backend/app/workflow/pending_sweeper.py`, `backend/app/media/media_enrichment.py`, `lib/widgets/pipeline/laya_triage_status_box.dart`, `web/src/cad/detail/` |
| **Database Postgres + PostGIS (`000`–`v2/012`), Redis 3-Tier/PubSub, Injeksi Data, & Infra** | [`CONSTRAINT.md`](CONSTRAINT.md) · [`INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md) · [`backend/README.md`](backend/README.md) · [`DEPLOY_FLOW.md`](DEPLOY_FLOW.md) | `backend/app/main.py`, `backend/app/config.py`, `backend/app/schema_models/`, `backend/app/cache/`, `backend/app/persistence/`, `backend/migrations/`, `backend/scripts/seeds/`, `compose.yaml`, `Dockerfile` |
| **Publikasi GitHub Pages, QA, Load/A-B Sandbox, Modularitas, & `.pycache`** | [`README.md`](README.md) · [`test/Test_Doc/README.md`](test/Test_Doc/README.md) · [`A_B_Testing/README.md`](A_B_Testing/README.md) · [`.pycache/README.md`](.pycache/README.md) | `test/Test_*/`, `test/conftest.py`, `.github/workflows/{ci,pages,security_audit}.yml`, `_config.yml` |

3. **Hierarki Kebenaran (*Truth Precedence*):**
   `Live Source Code + CONSTRAINT.md` **>** `DocsArchive/INTEGRATION_CONTRACTS.md` **>** `DESIGN.md` *(aturan bisnis/MVC/keamanan selalu menang atas arah estetika)* **>** `DEPLOY_FLOW.md` **>** `README.md` / `ARCHITECTURE.md` / `SECURITY.md` / `PRIVACY.md` / `backend/README.md` / `tools/README.md` / `test/Test_Doc/README.md`.

---

## 2. Peta Dokumen Aktif Repositori

- **Publik & Standar Reviewer (Root):** [`README.md`](README.md), [`ARCHITECTURE.md`](ARCHITECTURE.md), [`SECURITY.md`](SECURITY.md), [`PRIVACY.md`](PRIVACY.md).
- **Tata Kelola Teknis & Operasional (Root, dikecualikan dari Pages):** [`AGENTS.md`](AGENTS.md), [`CONSTRAINT.md`](CONSTRAINT.md), [`DESIGN.md`](DESIGN.md), [`DEPLOY_FLOW.md`](DEPLOY_FLOW.md).
- **Kontrak Domain & Paket:** [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md), [`backend/README.md`](backend/README.md), [`tools/README.md`](tools/README.md), [`test/Test_Doc/README.md`](test/Test_Doc/README.md), [`A_B_Testing/README.md`](A_B_Testing/README.md), [`.pycache/README.md`](.pycache/README.md).

---

## 3. Standar Anti-Slop, Chrome Modern Web Guidance, Modularitas, & Isolasi Bug

### A. Integrasi Wajib Anti-Slop & Modern Web Guidance (Gitignored Lokal)
1. **Lokasi & Bootstrap Lokal (`.gitignore`):** Skill `anti-slop` (`.agents/skills/antislop*/SKILL.md`) dan `GoogleChrome/modern-web-guidance` (`.agents/skills/modern-web-guidance/SKILL.md`) diabaikan Git lewat [`.gitignore`](.gitignore) (`/.agents/`, `/skills-lock.json`, `/anti-slop/`). Jika di mesin baru belum ada, jalankan:
   `npx skills add miqdadbadjuber/anti-slop -a antigravity -s '*' -y` dan `npx --yes skills add GoogleChrome/modern-web-guidance -a antigravity -s '*' -y`.
2. **Standar Coding (`antislop-code` + `CONSTRAINT.md`):**
   - **Larangan Komentar Slop:** Dilarang menulis banner pemisah dekoratif (`// ========`, `# --------`), label ALL CAPS kosong, emoji di komentar/heading, narasi baris-demi-baris, maupun komentar yang sekadar mengulang nama fungsi/variabel.
   - **Yang Dipertahankan:** Komentar ringkas yang menjelaskan **"mengapa"** (invarian, tradeoff concurrency, workaround platform) serta docstring publik, tanpa mengubah logika eksekusi saat merapikan komentar.
3. **Standar UI/UX (`DESIGN.md` + `antislop` + `modern-web-guidance`):**
   - Sebelum mengubah UI klien, ikuti protokol mode (`During` / `After`), `Design Read` + 3 dial (`ENERGY`, `RHYTHM`, `MOTION`), serta **Delivery Gate 4 Blok (`PASS/FAIL`)** pada [`DESIGN.md`](DESIGN.md).
   - **Admin CLI Dikecualikan:** Seluruh aturan overhaul UI/UX klien **TIDAK** berlaku untuk Admin CLI (`tools/commencys_admin_cli.mjs`, `tools/admin_cli/`, `web/src/cad/`).

### B. Modularitas Kohesif, Anti-Line-Cramming, & Formatter Otomatis
1. **Batas Kohesi Berkas & Folder:** Setiap `.dart` di `lib/`, `.js`/`.mjs` fungsional di `web/` + `tools/` (selain `web/assets/` & `leaflet.js`), dan modul Python di `backend/app/` wajib **`<= 350 LOC`** (target `<= 250 LOC`). Setiap folder di `lib/`, `backend/`, `web/`, `test/`, dan `DocsArchive/` wajib **`<= 20` berkas langsung**.
2. **Larangan Keras *Line-Cramming* & Wajib Formatter/Typing:** Dilarang memampatkan beberapa pernyataan dalam satu baris (`a; b` / `if cond: return x` / `with lock: return ...`). Seluruh kode Python di `backend/app/` & `backend/scripts/` wajib lolos `ruff check` (`pyproject.toml`, termasuk `C901 <= 20` & aturan keamanan `S`), `ruff format --check`, dan `mypy --follow-imports=silent backend/app`. Dilarang menambah *module-level mutable global singleton* baru; gunakan FastAPI `app.state` DI atau persistensi Postgres/Redis.
3. **Pure / Leaf Isolation & Kemurnian Permukaan:** Pisahkan fungsi murni, mapper payload, validasi, dan helper hardware dari komponen UI / controller / route handler. Zero file `.html` statis dan zero rute `.html` di router backend; zero Dart untuk Admin CAD; impor Python wajib berawalan `backend.app.*`; seluruh `__pycache__` diarahkan ke `.pycache/`.

### C. Siklus Eksekusi One-Shot & Isolasi Bug (Zero "Nambal Sulam")
1. **Tahap 0 — Deep Architectural Pause & Dependency Trace:** Telusuri rantai lengkap `UI/Widget -> Controller -> API/WS Route -> Workflow/Service -> 3-Tier State (Redis + CanonicalFallbackStore + StateStore PG/SQLite) -> Consumers -> Tests`. Baca file target & pemanggilnya (*zero guessed signatures*).
2. **Tahap 1 — Bug & Scope Isolation:**
   - Perbaiki **akar masalah**, bukan gejala (`setTimeout` palsu, `try-catch` kosong, `!important` berantai, atau mock dangkal dilarang).
   - Jaga konsistensi kode status HTTP (`400`, `401`, `403`, `404`, `409`, `422`, `503`).
   - **Aturan Fail-Stop 2-Strike:** Jika perbaikan pada bug/tes yang sama gagal **2 kali**, hentikan tambal-sulam; baca ulang graf ketergantungan penuh dan perbaiki akar penyebab sebenarnya.
3. **Tahap 2 — Unified Implementation & Clean Management:**
   - Ubah produsen, kontrak, dan konsumen serentak dalam satu putaran bersih.
   - Hormati kompatibilitas lintas-platform (`macOS`, `Android`, `Windows`): guard `MethodChannel`, `pathlib.Path`/`node:path`, dan pertahankan `5` file Kotlin di `android/app/src/main/kotlin/`.
   - **Kebersihan Workspace, Atomic Commit Hygiene, & `.env` Blind Rule:** Dilarang keras membaca isi mentah `.env` atau mencetak secret, URI DB, password, PII, atau path mesin lokal ke chat/log/kode/MD. Pecah perubahan besar menjadi commit atomik per domain (hindari mega-commit ratusan file atau commit `wip` di `main`). Test otomatis wajib memakai SQLite + `MemoryRedisFallback` terisolasi via [`test/conftest.py`](test/conftest.py) (atau container CI/Docker lokal terisolasi).

---

## 4. Gerbang Verifikasi Wajib (Zero Regression)

Jangan pernah menyatakan **"selesai"** sebelum seluruh gerbang yang relevan (atau penuh bila lintas-lapisan) berjalan nyata dan **100% hijau** sesudah edit terakhir:

```powershell
# 1. Bersihkan cache Python & pastikan pipeline .pycache aktif
.\.venv\Scripts\python.exe -B backend\scripts\clean_pycache.py

# 2. Lint, format, type-check, SAST, validasi Docker Compose, & suite Pytest
uvx ruff check backend/app backend/scripts
uvx ruff format --check backend/app backend/scripts
uvx mypy --follow-imports=silent backend/app
uvx bandit -r backend/app backend/scripts -ll -q
docker compose config -q
.\.venv\Scripts\python.exe -m pytest -q

# 3. Node Admin CLI, Vault AES-GCM, & CAD Web JS (kecualikan node_modules)
$files = Get-ChildItem -Recurse -Filter *.test.mjs test | Where-Object { $_.FullName -notmatch '\\node_modules\\' } | ForEach-Object { $_.FullName }; node --test $files

# 4. Analisis statis & suite uji Flutter
flutter analyze --no-pub
flutter test --no-pub --timeout 25s

# 5. Browser E2E + Lighthouse (saat menyentuh lib/, web/, tools/, atau router)
npx --prefix test/Test_E2E_Browser playwright test -c test/Test_E2E_Browser/playwright.config.mjs
```

**Syarat Pelaporan Akhir:** Laporkan hanya file, simbol, jumlah tes, dan hasil perintah yang **benar-benar diamati** pada sesi tersebut.
