# A_B_Testing — Local Dual-User Sandbox (Flutter Web + Widget Only)

Folder ini disiapkan agar seluruh tim dan pengembang di **satu laptop** (Windows, macOS, atau Linux) dapat menguji **dua akun pengguna berbeda secara bersamaan** untuk **Flutter Web App** dan **Commensys Widget (`/widget-home`)**, terhubung ke **1 FastAPI backend bersama (`:8000`)**.

> **Pemisahan Surface:** Konfigurasi di folder ini **khusus untuk Flutter Web App & Widget**. Admin Web CAD tetap berjalan terpisah dan aman melalui loopback CLI (`http://127.0.0.1:1880` via `node tools/commencys_admin_cli.mjs`).

---

## Mengapa Setiap Instans Terisolasi

1. **Dual Loopback Origin + Per-Instance Scoping:**
   - **Instance A** berjalan di `http://127.0.0.1:8080/?instance=user_a&api=http://127.0.0.1:8000&fresh=1`
   - **Instance B** berjalan di `http://127.0.0.1:8082/?instance=user_b&api=http://127.0.0.1:8000&fresh=1`
   - Bahkan jika Anda membuka tab tambahan dengan `?instance=<tag>` berbeda di port yang sama, `WebInstanceScope` di Flutter mengisolasi `SessionStorageAdapter`, `DeviceIdentityHelper`, `AppConfig`, `OfflineQueueStore`, dan watermark notifikasi Widget (`WidgetNotificationSeenPrefs`) per instans.
2. **Backend Bersama (`:8000`):**
   - Kedua instans mengirim sinyal WebRTC, lokasi relawan, pembaruan tiket, dan blokir/mute ke server FastAPI yang sama agar interaksi real-time antar 2 akun langsung terlihat.

---

## Cara Menjalankan (1 Perintah)

### Windows
```powershell
.\A_B_Testing\start_ab_sandbox.bat --open
```

### macOS / Linux
```bash
chmod +x A_B_Testing/start_ab_sandbox.sh
./A_B_Testing/start_ab_sandbox.sh --open
```

### Opsi CLI Tambahan
- `--rebuild` — Kompilasi ulang `build/web` dari `lib/` saat kode Flutter diubah *(tetap menjaga `web/` tanpa file `.html` statis)*.
- `--seed-hendra` — Menjalankan injeksi idempoten `backend/scripts/seeds/inject_hendra_participants.py` untuk memastikan 5 partisipan riil pada event **Hendra Wijaya** (`LAI1904HE`).
- `--no-backend` — Hanya jalankan dua port Flutter Web (`:8080` & `:8082`) dan pakai backend `:8000` yang sudah aktif.
- `--check` — Menampilkan URL instans & konfigurasi tanpa menyalakan server.

---

## Skenario Uji A/B Cepat (Hendra Wijaya Event & In-App Call / Block)

1. Pada **Window A (`:8080`, `instance=user_a`)**, login sebagai salah satu dari 5 partisipan sandbox pada event **Hendra Wijaya (`LAI1904HE` · Dahan Pohon Menjuntai)**:
   - Email: `vol.a@commensys.local`
   - Password: nilai env `COMMENCYS_DEV_SEED_PASSWORD` yang diset saat menjalankan `--seed-hendra`
   - Display Name: `Relawan A Sandbox`
2. Pada **Window B (`:8082`, `instance=user_b`)**, login menggunakan akun penguji kedua (mis. `nadia.kusuma@commensys.local` dengan sandi `COMMENCYS_DEV_SEED_PASSWORD`, atau akun reporter/relawan Anda sendiri).
3. Uji kedua permukaan:
   - Buka **Detail Event `Dahan Pohon Menjuntai` (Hendra Wijaya)** -> pastikan bagian **Volunteers** menampilkan **5 partisipan sandbox** (`Relawan A Sandbox`, `Nadia Kusuma`, `Bima Pratama`, `Tari Wulandari`, `Rafiandra Putra`).
   - Klik chip profil partisipan, uji **Voice / Video Call** antar A dan B, lalu uji **Block Call / Mute Event** untuk memastikan perubahan status langsung memblokir panggilan & menyembunyikan tiket secara global.
   - Dari **Pengaturan -> Page HP Dummy & Widget** (atau URL Widget `?instance=user_a` / `user_b`), pastikan notifikasi Widget di Window A dan Window B berjalan independen tanpa saling menimpa sesi.
