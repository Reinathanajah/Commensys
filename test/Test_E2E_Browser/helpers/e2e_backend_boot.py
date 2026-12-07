"""Isolated E2E backend boot script servingFastAPI on loopback with seeded E2E test data."""

from __future__ import annotations

import os
from pathlib import Path
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[3]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from backend.pycache_pipeline import configure_pycache  # noqa: E402

configure_pycache(ROOT)

def _configure_isolated_env() -> Path:
    tmp_dir = Path(os.environ.get("E2E_TMP_DIR") or tempfile.mkdtemp(prefix="commensys-e2e-")).resolve()
    tmp_dir.mkdir(parents=True, exist_ok=True)
    for suffix in ("", "-wal", "-shm", "-journal"):
        (tmp_dir / f"e2e-state.sqlite3{suffix}").unlink(missing_ok=True)
    os.environ["APP_ENV"] = "development"
    os.environ["STRICT_ADMIN_AUTH"] = "0"
    os.environ["CORS_ORIGINS"] = "http://127.0.0.1:18180,http://127.0.0.1:18181,http://localhost:18180,http://localhost:18181"
    os.environ["STATE_BACKEND"] = "sqlite"
    os.environ["STATE_PATH"] = str(tmp_dir / "e2e-state.sqlite3")
    os.environ["MEDIA_DIR"] = str(tmp_dir / "media")
    os.environ["AUDIT_ARCHIVE_DIR"] = str(tmp_dir / "audit_archive")
    os.environ["LAYA_BASE_URL"] = ""
    os.environ["EMAIL_AUTH_ENABLED"] = "0"
    os.environ["REDIS_FORCE_LIVE"] = "0"
    os.environ["R2_API_ENDPOINT"] = ""
    os.environ["R2_BUCKET_NAME"] = ""
    os.environ["COMMENCYS_FORCE_MEMORY_REDIS"] = "1"
    os.environ["COMMENCYS_FAST_TEST_KDF"] = "1"
    os.environ.setdefault("SEED_REPORTER_ID", "usr_wahibjosh")
    os.environ.setdefault("SEED_REPORTER_USERNAME", "wahibjosh")
    os.environ.setdefault("SEED_REPORTER_DISPLAY_NAME", "Wahib Josh")
    os.environ.setdefault("SEED_REPORTER_PASSWORD", "joshwahib")
    os.environ.setdefault("SEED_REPORTER_PHONE", "+628117998790")
    os.environ.setdefault("SEED_REPORTER_EMAIL", "wahibjosh@gmail.com")
    os.environ.setdefault("SEED_VOLUNTEER_ID", "usr_vol_ahmad")
    os.environ.setdefault("SEED_VOLUNTEER_USERNAME", "vol-ahmad")
    os.environ.setdefault("SEED_VOLUNTEER_DISPLAY_NAME", "Ahmad Relawan")
    os.environ.setdefault("SEED_VOLUNTEER_PASSWORD", "ahmadrelawan2026")
    os.environ.setdefault("SEED_VOLUNTEER_PHONE", "+6281298443211")
    os.environ.setdefault("SEED_VOLUNTEER_EMAIL", "ahmad@commensys.local")
    os.environ.setdefault("SEED_ADMIN_DISPLAY_NAME", "The-Chosen-One")
    os.environ.setdefault("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")
    return tmp_dir


def _seed_e2e_baseline(tmp_dir: Path) -> None:
    import uvicorn  # noqa: F401
    from backend.app import auth_service, main
    from backend.app.auth.crypto import hash_password
    from backend.app.incident_workflow import audit_entry, base_ticket, bump, now_iso, record_pipeline_stage

    main.configure_state_store(tmp_dir / "e2e-state.sqlite3")
    auth_service.auth_service.submit_user_survey("usr_wahibjosh", profession="Karyawan Swasta", interest_text="Pohon tumbang dan darurat warga")
    auth_service.auth_service.submit_user_survey("usr_vol_ahmad", profession="Relawan Lapangan", interest_text="Medis dan evakuasi Depok")
    store_obj = main._require_store()
    sender_rec = {
        "id": "usr_e2e_sender", "username": "e2e_sender", "display_name": "Pelapor Live E2E",
        "password_hash": hash_password("E2eSender#2026"), "phone": "+6281990001122", "email": "e2e_sender@commensys.local",
        "role": "reporter", "verified": True, "bio": "", "instagram": "", "avatar_data": None,
        "is_dummy": False, "protected": False, "initial_lat": None, "initial_lng": None, "created_at": now_iso(), "updated_at": now_iso(),
    }
    with auth_service.auth_service._lock:
        auth_service.auth_service._users_by_id["usr_e2e_sender"] = sender_rec
    store_obj.upsert_user(sender_rec)
    auth_service.auth_service.submit_user_survey("usr_e2e_sender", profession="Warga Sipil", interest_text="Laporan kejadian sekitar")
    seeds = [
        ("SOS900E2E1", "Genangan Darurat Margonda", "Air meluap menutup lajur kanan.", "flood", "critical", "P1", -6.3685, 106.8315, "Margonda Raya, Beji, Kota Depok, Jawa Barat"),
        ("FAS900E2E2", "Pohon Tumbang Kukusan", "Menghalangi akses jalan warga.", "facility", "medium", "P2", -6.3621, 106.8195, "Kukusan, Beji, Kota Depok, Jawa Barat"),
    ]
    for tid, title, desc, cat, sev, urg, lat, lng, loc in seeds:
        t = base_ticket(ticket_id=tid, title=title, description=desc, category=cat, severity=sev, latitude=lat, longitude=lng, location_source="gps", reporter_name="Wahib Josh", reporter_ref="usr_wahibjosh", reporter_verified=True, location_name=loc, urgency=urg, urgency_source="coordinator_corrected")
        t["status"], t["triage_status"] = "broadcast", "reviewed"
        record_pipeline_stage(t, "broadcast", actor_ref="usr_adm_e2e")
        bump(t)
        main._store[tid] = t
        entry = audit_entry(tid, "usr_adm_e2e", "e2e_seed", detail={"status": "broadcast"}, model_version=None)
        main._record(entry)
        store_obj.commit_change(tid, t, entry)


def main_boot() -> None:
    tmp_dir = _configure_isolated_env()
    _seed_e2e_baseline(tmp_dir)
    import uvicorn
    from backend.app import main

    port = int(os.environ.get("E2E_API_PORT", "18100"))
    uvicorn.run(main.app, host="127.0.0.1", port=port, log_level="warning")


if __name__ == "__main__":
    main_boot()
