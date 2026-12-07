# Commensys Global `dummy/` Directory

Semua berkas yang bersifat dummy/simulasi/seed dikonsentrasikan pada satu folder utama `dummy/` sambil mempertahankan struktur subfolder asalnya:

- `dummy/lib/screens/phone_dummy/` — Layar HP dummy, status bar, bilah notifikasi tarik-turun, & sheet login akun (terhubung ke widget, panggilan WebRTC, dan OS notification nyata).
- `dummy/lib/shell/phone_dummy_route_host.dart` — Host rute `/phone-dummy` & `/widget-home` yang menautkan layanan nyata `AppShellServices`.
- `dummy/lib/widgets/settings/dummy_user_qa_card.dart` — Kartu QA pengelolaan akun dummy khusus admin.
- `dummy/lib/services/location/navigation_step_simulator.dart` — Interpolator langkah simulasi rute untuk QA.
- `dummy/backend/app/auth/accounts/dummy_ops.py` & `dummy/backend/app/routers/accounts/dummy_users_router.py` — Operasi & endpoint akun dummy (terproteksi `403` pada produksi).
- `dummy/backend/scripts/purge_demo_data.py` & `seeds/` — Seeder dev/sandbox serta utilitas pembersihan data demo pra-produksi.
