# DESIGN.md — Commensys UI/UX Governance, MVC Guardrails, & Design System

> [!IMPORTANT]
> **MANDAT ANTI-REGRESI, RESPONSIVITAS, & PENGAWALAN KONTRAK:** Seluruh perubahan UI/UX pada Flutter App (`lib/`, termasuk `lib/widgets/home_widget/` & `lib/screens/phone_dummy/`) maupun Android Native Widget (`android/app/src/main/kotlin/com/commencys/app/widget/`) **WAJIB nol regresi** terhadap logika bisnis, MVC/ChangeNotifier klien, & pipeline backend, serta **WAJIB responsif penuh** lintas mobile sempit (`< 600 px`), tablet (`600–1024 px`), & desktop (`> 1024 px`) tanpa *horizontal overflow* dan dengan target sentuh `>= 44 px`.  
> **Hierarki Kebenaran:** Apabila arahan estetika berkonflik dengan [`CONSTRAINT.md`](CONSTRAINT.md) atau [`DocsArchive/INTEGRATION_CONTRACTS.md`](DocsArchive/INTEGRATION_CONTRACTS.md), maka **aturan bisnis, MVC, privasi koordinat, & Non-112/SPGDT selalu menang**.

---

## 1. Batas Wilayah Kerja (*Scope Lock*)

| Permukaan | Status Overhaul UI/UX | Target Berkas |
|---|---|---|
| **Flutter Mobile & Desktop App (Android / macOS)** | **DALAM CAKUPAN** | `tokens.json`, `lib/theme/`, `lib/shell/`, `lib/screens/`, `lib/widgets/` *(termasuk `lib/widgets/home_widget/` & `lib/screens/phone_dummy/`)* |
| **Android Native Pinched Widget** | **DALAM CAKUPAN** | `android/app/src/main/kotlin/com/commencys/app/widget/`, `android/app/src/main/res/values/{colors,styles}.xml` |
| **Admin Web CAD & CLI (`:1880`)** | **DIKECUALIKAN KERAS (*OUT OF SCOPE*)** | `tools/commencys_admin_cli.mjs`, `tools/admin_cli/`, `web/src/cad/`, `backend/app/admin/` |
| **Web Volunteer Legacy (`:8081`)** | **DIPURGE PERMANEN** | `web/src/volunteer/*` & `/api/auth/widget-session` telah dihapus permanen |

---

## 2. Protokol `antislop` + Chrome `modern-web-guidance`

1. **Skill Lokal (Gitignored di `.agents/skills/`):**
   - `antislop`, `antislop-ui`, `antislop-human` (+ `contrast-check.py`), `antislop-layoutmobile`, `antislop-copywriting`, `antislop-code`.
   - `modern-web-guidance` (`npx --yes modern-web-guidance@latest search "<query>"` & `retrieve "<id>"`; dilarang mengubah `.mwgrc` atau mengaktifkan fitur volatile tanpa instruksi eksplisit).
2. **Alur Kerja Wajib Sebelum Edit UI:**
   - Selesaikan mode `antislop` (`During` / `After`), deklarasikan 1 baris **Design Read** (`Reading this as: <page kind> for <audience>, in a <visual language> style, dial <ENERGY/RHYTHM/MOTION>`) serta alasan 1 kalimat per keputusan visual utama (`R-31`).
   - Terapkan strategi **View-First Strangler**: bekukan lapisan `lib/models/`, `lib/services/`, dan `controller*.dart` saat merombak widget presentasi; pertahankan seluruh callback, listener, `WidgetsBindingObserver`, dan `Key(...)` uji (seperti `Key('laya-triage-loading')`, `Key('laya-triage-result')`).
   - Jalankan **Delivery Gate 4 Blok (`PASS/FAIL`)** + cek kontras `contrast-check.py` (WCAG AA `>= 4.5:1` teks normal, `>= 3.0:1` teks `>= 18px` & kontrol interaktif) sebelum menyerahkan hasil.
3. **Konvergensi Praktis `antislop` + `modern-web-guidance`:**
   - **Form & Autofill:** Label eksplisit, `AutofillGroup` + `AutofillHints` (`username`, `newPassword`, `oneTimeCode`), `TextInputAction`, validasi setelah interaksi/blur/submit (tidak memerah saat baru dimuat), dan bersihkan error saat pengguna mengetik memperbaiki.
   - **Gerak & Performa:** Bungkus backdrop/shader/painter berat dengan `RepaintBoundary`, hormati `MediaQuery.disableAnimations` / `prefers-reduced-motion`, dan guard spinner loop agar `WidgetTester.pumpAndSettle()` tidak menggantung (pola `_shouldAnimateSpinner()` pada `LayaTriageStatusBox`).
   - **Aksesibilitas & Dosis Visual:** Target sentuh `>= 44 px`, dukungan `TextScaler` (`1.4x–2.0x`) & lebar `320 px`, navigasi keyboard (`Tab`/`Enter`/`Escape`), maksimal `1–2` overlay glass (`LiquidGlassBox`), minim glow, nol em dash (`—`) di teks UI, nol angka/testimoni palsu, dan wajib memiliki state **Empty**, **Loading/Pending**, & **Error/Offline retry**.
   - **Modularitas:** Setiap berkas `.dart` / `.js` / `.mjs` wajib **`<= 350 LOC`** (target `<= 250 LOC`) dan setiap direktori **`<= 20` berkas langsung**.

---

## 3. Kontrak Anti-Regresi Client MVC -> Backend Pipelines

Selama perubahan UI/UX, setiap alur end-to-end berikut wajib tetap utuh:

1. **App Shell & Bootstrap (`lib/main.dart`, `lib/app_shell.dart`, `lib/shell/`):**
   - Rute kanonik `/`, `/sos`, `/report`, `/map`, `/alerts`, `/settings`, `/app`, `/reporter`, `/survey`, `/auth`, `/phone-dummy`, `/widget-home` tetap aktif.
   - Startup menjaga urutan `AppConfig.loadSavedBaseUrl()` -> `AuthSessionService.restoreSession()` -> `OfflineSubmissionQueue` -> `/ws/alerts` (`AppConfig.wsUrlFor`), serta `SemanticsBinding.instance.ensureSemantics()` pada Flutter Web.
   - Bebas gimik chrome HP palsu (`Dynamic Island`, jam `09:41`, `5G`, frame `392x844`) dan patuh charter **Non-112/SPGDT** (tidak mengklaim layanan darurat resmi `110`/`112`/`113`/`118`/`119`).
2. **Auth, OTP, & Profil (`AuthScreen`, `SettingsScreen`):**
   - Alur `AuthStep` (`splash`, `signIn`, `signUp`, `checkEmail`) + Forgot Password + in-app survey profesi/minat + nomor telepon tervalidasi `+62` tetap terikat ke `/api/auth/*` (`scrypt$`, JWT HS256, Resend OTP flag-safe).
   - `BackendConnectionCard` (URL switcher + probe `/health` & `/health/database` + flush antrean offline), `ProfileReportAccountCard`, dan `DELETE /api/auth/me` (error bersih `HTTP 400` *last-admin guard* + reset sesi & stop polling saat `200`) tetap berfungsi.
3. **SOS Home, Form Laporan, & Idempotensi (`SosScreen`, `ReportScreen`, `ReporterCoherenceController`):**
   - Single active broadcast guard (`hasActiveBroadcast` / `HTTP 409`), pembatalan countdown SOS otomatis saat app `paused`/`hidden`/`detached`, header `Idempotency-Key` persisten via `OfflineSubmissionQueue`, izin perangkat keras kamera/mikrofon eksplisit dengan cleanup `Directory.systemTemp`, dan *immutability* laporan asli pelapor.
4. **Tiket, Receipt, Audio `Range 206`, & Laya Non-Blocking (`AlertsScreen`, `ReceiptCard`, `LayaTriageStatusBox`):**
   - Monotonic stage reconciliation (`acknowledged -> broadcast -> offered -> accepted -> resolved/cancelled`, `pipeline_event_merger.dart`), `LayaTriageStatusBox` non-blocking (`Key('laya-triage-loading')` & `Key('laya-triage-result')`), `Cancel` hanya untuk `{acknowledged, broadcast, offered}`, `Resolve` aktif untuk `accepted`, dan `IncidentAudioPlayerService` single playback lock dengan header auth `Range 206`.
5. **Peta Mobile, Privasi Koordinat, & Rute OSRM (`MapScreen`, `LiveLocationController`, `ResponderTrackerController`):**
   - Privasi koordinat `COARSE_DECIMALS=3` (~110 m) untuk feed publik/pra-accept, `/api/volunteer/tasks/{id}/route-preview` pra-accept & `/api/eta` hanya pasca-accept (`HTTP 409` pra-accept), recovery izin lokasi (`onActivateLocation`/`onOpenSettings`), fallback error tile OSM, banner kedatangan responder (`<= 25m`), & jendela siaran `5 km` (`BROADCAST_RADIUS_M=5000`).

---

## 4. Arah Visual & Inventaris Elemen Layar Utama (`lib/`)

### A. Sistem Token Global (`tokens.json` -> `app_tokens.dart` -> `app_theme.dart`)
- **Identitas Visual:** Dominasi latar biru dongker gradasi ke biru laut (`AppTokens.brandCanvasGradient`) dipadukan permukaan kartu terang/putih bersih dan ikon aksi putih penuh tanpa border gelap di halaman gelap; tipografi seragam lintas layar, teks ringkas tidak bertele-tele, serta transisi halaman/modal yang halus (`Slide`/`Fade`/scale dengan guard reduced-motion).
- **Warna Semantik Terpisah:** Urgensi **P1–P4**, akurasi GPS (`<= 25m`, `26–50m`, `> 50m`), dan status Laya (`pending`, `ai`, `reviewed`, `fallback`), seluruhnya tersinkronisasi satu sumber di `tokens.json` -> `lib/theme/` -> `android/.../values/colors.xml`.
- **Aset Visual Aktif:** `assets/images/Logo_Gambar_crop.png`, `assets/images/Logo_Title_crop.png`, `android/app/src/main/res/drawable/logo_commensys.png`.

### B. Ringkasan Layar & Elemen Wajib
| Domain Layar | Berkas Target Utama | Elemen Inti & Alur Wajib |
|---|---|---|
| **Auth, Onboarding, & Edge States** | `lib/screens/auth*`, `lib/shell/post_auth_greeting_curtain.dart`, `lib/widgets/auth/*`, `lib/widgets/permissions/*` | Intro canvas gradasi biru, Welcome + Sign In / Sign Up (`AutofillGroup`, telepon `+62`, password strength checklist, OTP Email, Forgot Password), in-app survey profesi/minat, greeting curtain (`"Welcome Back"` login vs `"Welcome"` register), dialog izin GPS/kamera/mikrofon, serta state Empty/Loading/Offline/`400`/`409`/`503`. |
| **Home SOS & Inform Event (`SosScreen`)** | `lib/screens/sos*`, `lib/widgets/sos/*`, `lib/widgets/voice/*`, `lib/widgets/directory/*` | Ringkasan profil + tanggal bergabung & tag acak deterministik dari backend, kartu tumpukan `See Ticket` (tap -> detail tiket termasuk foto & voice note), tombol `Inform an Event` -> buffer form 3 tahap (kategori -> minimal 1 dari foto/suara/deskripsi -> ringkasan & `Proceed`/`Cancel`), kalender riwayat aktivitas 1 tahun, statistik bulanan nyata, serta kontrol SOS + countdown batal aman & modal receipt aktif. |
| **Peta Mobile (`MapScreen`)** | `lib/screens/map*`, `lib/widgets/map/*` | Kanvas `OsmMap`, pin pengguna/anggota online/insiden `P1–P4`/klaster DBSCAN (`150m`/`30m`), rute OSRM (atau estimasi garis lurus jujur saat offline), banner `ResponderTrackingBanner` (`<= 25m`), overlay recovery GPS/tile error, dan `LocationPicker` manual. |
| **Feed Tiket & Laporan (`AlertsScreen`, `ReportScreen`)** | `lib/screens/alerts*`, `lib/screens/report*`, `lib/widgets/{alerts,receipt,pipeline}/*` | Status WS, banner antrean offline, filter (`all`, `active`, `accepted`, `resolved`, `tasks`), kartu insiden, modal detail & `ReceiptCard` (Non-112 badge, stepper WIB, `LayaTriageStatusBox`, audio `Range 206`, foto bukti, aksi role-aware), serta form laporan tervalidasi. |
| **Profil & Pengaturan (`SettingsScreen`)** | `lib/screens/settings*`, `lib/widgets/{profile,settings,account}/*` | Identitas & editor profil/avatar (`+62`, profesi, minat, ikon putih borderless), preferensi notifikasi & lokasi, `BackendConnectionCard`, `DummyUserQaCard` (non-prod only), `ProfileReportAccountCard`, ganti sandi, sign out, & Danger Zone hapus akun (`400` last-admin guard). |

---

## 5. Pinched-Pipe Home Widget, Page HP Dummy, & One-Way Notifications

- **Pemisahan Struktur:**
  - **Page HP Dummy:** [`dummy/lib/screens/phone_dummy/`](dummy/lib/screens/phone_dummy/) (`/phone-dummy`) — ruang kiri-atas khusus widget + ikon aplikasi Commensys.
  - **Real Kode Widget:** [`lib/widgets/home_widget/`](lib/widgets/home_widget/) (`/widget-home`), [`lib/services/notifications/`](lib/services/notifications/), [`android/app/src/main/kotlin/com/commencys/app/widget/`](android/app/src/main/kotlin/com/commencys/app/widget/), dan [`backend/app/matching/chatbox/`](backend/app/matching/chatbox/).
- **Bentuk & Kontrol (`CommensysPinchedWidget`):**
  - Kontainer borderless siluet pipa menyempit di tengah berlatar gradasi biru dongker (`#061126 -> #0A1B3D -> #0E2552`), berisi **tepat dua lingkaran `48x48`** dengan border putih `2.5px`:
    1. **Lingkaran Kiri (Notifikasi / Amplop):** Fill `#10326E`, ikon amplop putih + **Red Dot (`#EF4444`)** real-time saat ada notifikasi belum dibaca. Membuka thread notifikasi satu arah kronologis (sticky date pill tersinkron `X-Device-Tz-Offset` tanpa embel `WIB`, auto-scroll + tombol cepat `Ke pesan terbaru`, bubble `#DBEAFE` teks hitam `#000000` dengan avatar mini & stempel `HH:mm`).
    2. **Lingkaran Kanan (SOS Cepat):** Fill `#DC2626`, ikon SOS putih; langsung membuka pop-up P1 Quick SOS (`InformEventBufferDialog`) tanpa membuka aplikasi utama.
- **Template Notifikasi Built-In (`GET /api/notifications`, `POST /api/notifications/seen`, `/ws/alerts`, Redis `notif:{seq,queue,dedup,seen_ver}:{uid}`):**
  - **Recommended (`sys:rec:{id}`):** Judul **`Recommended`** (`#1D4ED8`), metadata (`Nama`, `Waktu Terbit` tanpa `WIB`, `Elapsed Time`, `Proses Terakhir`), kategori, & persentase triase Laya (`P1`–`P4`).
  - **3 Template Admin (dari Admin CAD):** `admin_event_purged`, `admin_status_adjusted`, `admin_triage_updated` (key kiri bold, status/triase berwarna WCAG AA pada `#DBEAFE`: `#B42318`, `#B33807`, `#147236`, `#1D4ED8`, `#475569`).
  - **2 Template Relawan (avatar lingkaran mini `CommensysAvatar`):** `volunteer_accepted` (`menerima penawaran` bold `#147236`) dan `volunteer_abandoned` (`membatalkan` bold `#B42318` + `Alasan` opsional).
  - **Showcase Demo Dev-Only:** `DM01PURGWA`, `DM02STATWA`, `DM03TRIAWA` hanya lewat CLI [`dummy/backend/scripts/seeds/demo_widget_seed.py`](dummy/backend/scripts/seeds/demo_widget_seed.py) (`COMMENCYS_ENABLE_DEV_SEEDS=1`).
