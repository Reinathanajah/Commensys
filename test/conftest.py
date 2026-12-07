# Menyiapkan direktori backend agar kontrak dan spesifikasi tes dapat mengimpor paket app.
# Berkas ini juga mengisolasi keadaan antar-tes: setiap tes memulai dari penyimpanan kosong.
#
# Isolasi ini bukan kemewahan. Tanpa itu, laporan dari satu tes akan terlihat oleh tes
# berikutnya, dan pemeriksaan seperti "hanya ada satu laporan" akan gagal karena alasan yang
# tidak ada hubungannya dengan perilaku yang sedang diuji.
import os
import sys
from pathlib import Path

import pytest

_REPO_ROOT = Path(__file__).resolve().parent.parent
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from backend.pycache_pipeline import configure_pycache, purge_stray_pycache  # noqa: E402

configure_pycache(_REPO_ROOT)

# Penyimpanan tes selalu berkas sementara, tidak pernah basis data server.
# Kredensial server ada di .env, jadi tanpa paksaan ini sebuah tes dapat menulis ke sana.

os.environ["APP_ENV"] = "development"
os.environ["STATE_BACKEND"] = "sqlite"
os.environ["STRICT_ADMIN_AUTH"] = "0"
os.environ["LAYA_BASE_URL"] = ""
os.environ["LAYA_WARMUP_ON_STARTUP"] = "0"
os.environ["LAYA_CLASSIFY_PATH"] = "/v1/systemone"
os.environ["LAYA_BATCH_PATH"] = "/v1/systemone/batch"
os.environ["OSRM_BASE_URL"] = ""
os.environ["OSRM_MOTORCYCLE_URL"] = ""
os.environ["OSRM_FOOT_URL"] = ""
os.environ["STT_BASE_URL"] = ""
os.environ["CLOUDFLARE_ORIGIN_VERIFY_SECRET"] = ""
os.environ["TRUSTED_PROXIES"] = "127.0.0.1,::1,localhost,testclient,10.0.0.0/8,100.64.0.0/10,172.16.0.0/12"
os.environ["REDIS_FORCE_LIVE"] = "0"
os.environ["EMAIL_AUTH_ENABLED"] = "0"
os.environ["OTP_DEV_HINT_ENABLED"] = "1"
os.environ["SERVE_PUBLIC_WEB"] = "1"
os.environ["R2_API_ENDPOINT"] = ""
os.environ["R2_BUCKET_NAME"] = ""
os.environ.setdefault("COMMENCYS_FORCE_MEMORY_REDIS", "1")
os.environ.setdefault("COMMENCYS_FAST_TEST_KDF", "1")
# Kredensial seed untuk lingkungan uji (termasuk CI tanpa .env); nilai runtime diambil dari .env.
os.environ.setdefault("SEED_REPORTER_ID", "usr_wahibjosh")
os.environ.setdefault("SEED_REPORTER_USERNAME", "wahibjosh")
os.environ.setdefault("SEED_REPORTER_DISPLAY_NAME", "Wahib Josh")
os.environ.setdefault("SEED_REPORTER_PASSWORD", "joshwahib")
os.environ.setdefault("SEED_REPORTER_PHONE", "+628117998790")
os.environ.setdefault("SEED_REPORTER_EMAIL", "wahibjosh@gmail.com")
os.environ.setdefault("SEED_REPORTER_ALIASES", "josh_reporter")
os.environ.setdefault("SEED_VOLUNTEER_ID", "usr_vol_ahmad")
os.environ.setdefault("SEED_VOLUNTEER_USERNAME", "vol-ahmad")
os.environ.setdefault("SEED_VOLUNTEER_DISPLAY_NAME", "Ahmad Relawan")
os.environ.setdefault("SEED_VOLUNTEER_PASSWORD", "ahmadrelawan2026")
os.environ.setdefault("SEED_VOLUNTEER_PHONE", "+6281298443211")
os.environ.setdefault("SEED_VOLUNTEER_EMAIL", "ahmad@commensys.local")
os.environ.setdefault("SEED_VOLUNTEER_ALIASES", "ahmad_volunteer,ahmad-relawan")
os.environ.setdefault("SEED_ADMIN_DISPLAY_NAME", "The-Chosen-One")
os.environ.setdefault("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")


@pytest.fixture(autouse=True)
def isolated_state(tmp_path, monkeypatch):
    # Beri setiap tes penyimpanan SQLite sendiri dan kosongkan cerminan di memori.
    from backend.app import admin_control, main, security_guards
    from backend.app.cache import (
        canonical_fallback_store,
        directory_micro_cache,
        redis_client,
        session_micro_cache,
    )
    from backend.app.config import get_settings
    from backend.app.persistence.health_probes import reset_probe_cache
    from backend.app.workflow.pending_sweeper import reset_sweeper_state

    # Konfigurasi dibaca sekali per proses. Tanpa pembersihan ini, tes yang mengubah
    # variabel lingkungan lewat monkeypatch — mis. CORS_ORIGINS — akan tetap membaca
    # nilai lama, dan lulus atau gagalnya tidak ada hubungannya dengan yang diuji.
    monkeypatch.setenv("APP_ENV", "development")
    monkeypatch.setenv("STRICT_ADMIN_AUTH", "0")
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("AUDIT_ARCHIVE_DIR", str(tmp_path / "audit_archive"))
    monkeypatch.setenv("EMAIL_AUTH_ENABLED", "0")
    monkeypatch.setenv("OTP_DEV_HINT_ENABLED", "1")
    monkeypatch.setenv("SERVE_PUBLIC_WEB", "1")
    monkeypatch.setenv("LAYA_WARMUP_ON_STARTUP", "0")
    monkeypatch.setenv("OSRM_BASE_URL", "")
    monkeypatch.setenv("OSRM_MOTORCYCLE_URL", "")
    monkeypatch.setenv("OSRM_FOOT_URL", "")
    monkeypatch.setenv("STT_BASE_URL", "")
    monkeypatch.setenv("CLOUDFLARE_ORIGIN_VERIFY_SECRET", "")
    monkeypatch.setenv("TRUSTED_PROXIES", "127.0.0.1,::1,localhost,testclient,10.0.0.0/8,100.64.0.0/10,172.16.0.0/12")
    monkeypatch.setenv("AUTH_JWT_SECRET", "commencys-local-dev-jwt-secret-change-in-prod")
    monkeypatch.setenv("ADMIN_CREDENTIAL_SECRET", "commencys-local-nodered-cred-secret-change-in-prod")
    monkeypatch.setenv("R2_API_ENDPOINT", "")
    monkeypatch.setenv("R2_BUCKET_NAME", "")
    get_settings.cache_clear()
    reset_probe_cache()
    reset_sweeper_state()
    admin_control.admin_control.reset()
    security_guards.rate_limiter.reset()
    security_guards.security_telemetry.reset()
    redis_client.reset_for_tests()
    canonical_fallback_store.clear()
    session_micro_cache.clear()
    directory_micro_cache.invalidate_local()
    main.configure_state_store(tmp_path / "state.sqlite3")
    main._store.clear()
    main._audit_log.clear()
    main._sos_idempotency.clear()
    main._sos_pending.clear()
    yield
    redis_client.reset_for_tests()
    canonical_fallback_store.clear()
    session_micro_cache.clear()
    directory_micro_cache.invalidate_local()
    security_guards.rate_limiter.reset()
    security_guards.security_telemetry.reset()
    admin_control.admin_control.reset()
    reset_probe_cache()
    reset_sweeper_state()
    get_settings.cache_clear()


def pytest_sessionfinish(session, exitstatus):
    purge_stray_pycache(_REPO_ROOT)
