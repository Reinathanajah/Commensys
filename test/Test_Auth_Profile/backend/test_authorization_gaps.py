# Celah otorisasi fase pengembangan — dikunci sebagai perilaku yang **disengaja**.
#
# Selama penyedia identitas belum dipasang, rute admin dan rute penyelesaian berjalan tanpa
# kredensial dan mencatat aktornya sebagai `coordinator:unverified`. Pemilik proyek memilih
# mempertahankan perilaku ini sampai identitas asli tersedia, jadi berkas ini bukan
# memuji celahnya: ia mencatatnya supaya perubahannya nanti terlihat sebagai perubahan,
# bukan sebagai kebetulan yang tiba-tiba hilang.
#
# Bila kelak kredensial diwajibkan, tes bertanda "CELAH" di bawah inilah yang akan gagal
# lebih dulu. Itu memang tujuannya.
from fastapi.testclient import TestClient

from backend.app import main

client = TestClient(main.app)


def _create():
    return client.post(
        "/api/incidents",
        json={
            "title": "Flooding near the market",
            "category": "other",
            "latitude": -6.2,
            "longitude": 106.8,
            "location_source": "manual",
        },
    ).json()


def _awaiting_review():
    # Antrean tinjauan hanya berisi laporan bertanda needs_review. Tandanya dipasang langsung
    # supaya tes ini tidak bergantung pada hasil triase, yang bukan hal yang sedang diuji.
    created = _create()
    main._store[created["id"]]["needs_review"] = True
    return created


def _audit_actions(incident_id):
    entries = client.get("/api/audit", params={"incident_id": incident_id}).json()
    return {entry["action"]: entry["actor"] for entry in entries}


# --- CELAH: rute admin tanpa kredensial -------------------------------------------------


def test_admin_route_runs_without_any_credential():
    _awaiting_review()
    response = client.get("/api/review-queue")

    # Inilah celahnya. Rute dashboard admin melayani permintaan tanpa identitas sama sekali.
    # Setelah identitas dipasang, baris ini harus menjadi 401.
    assert response.status_code == 200


def test_credentialless_admin_access_does_not_also_disclose_exact_locations():
    # Batas celah ini penting: yang bocor adalah daftar laporan, bukan lokasi tepatnya.
    # Kebijakan koordinat tetap berlaku karena aktornya `None`, bukan karena aktornya admin.
    created = _awaiting_review()
    entries = client.get("/api/review-queue").json()

    entry = next(item for item in entries if item["id"] == created["id"])
    assert entry["location_precision"] == "coarse"
    assert "latitude" not in entry
    assert entry["approx_latitude"] == -6.2


def test_admin_route_rejects_a_recognised_non_admin_role():
    _awaiting_review()
    response = client.get(
        "/api/review-queue", headers={"Authorization": "Dev volunteer:volunteer-1"}
    )

    # Kredensial yang dikenali tetapi salah peran tetap ditolak — celahnya hanya berlaku
    # ketika tidak ada kredensial sama sekali.
    assert response.status_code == 403


def test_admin_route_rejects_an_unrecognised_header():
    _awaiting_review()
    response = client.get(
        "/api/review-queue", headers={"Authorization": "Bearer some.jwt.token"}
    )

    # Header yang tidak dikenali bukan anonim. Memperlakukannya sebagai anonim akan
    # menyamarkan kesalahan integrasi sebagai akses yang sah.
    assert response.status_code == 401


# --- CELAH: aktor tercatat belum terverifikasi -------------------------------------------


def test_correction_without_a_credential_is_recorded_as_unverified():
    created = _create()
    client.post(
        f"/api/incidents/{created['id']}/correct", json={"urgency": "P1"}
    )

    assert _audit_actions(created["id"])["correct"] == "coordinator:unverified"


def test_offer_without_a_credential_is_recorded_as_unverified():
    created = _create()
    response = client.post(
        f"/api/incidents/{created['id']}/offer", json={"volunteer_ref": "volunteer-1"}
    )

    # Penawaran tercatat, tetapi riwayat tidak boleh menyiratkan koordinator yang tidak ada.
    assert response.status_code == 200
    assert response.json()["offer"]["offered_by"] == "coordinator:unverified"


def test_resolution_requires_authenticated_and_authorized_actor():
    created = _create()
    client.post(
        f"/api/incidents/{created['id']}/offer", json={"volunteer_ref": "volunteer-1"}
    )
    client.post(
        f"/api/incidents/{created['id']}/accept",
        json={},
        headers={"Authorization": "Dev volunteer:volunteer-1"},
    )
    unauthenticated = client.post(f"/api/incidents/{created['id']}/resolve", json={})
    assert unauthenticated.status_code == 401

    wrong_role = client.post(
        f"/api/incidents/{created['id']}/resolve",
        json={},
        headers={"Authorization": "Dev reporter:someone"},
    )
    assert wrong_role.status_code == 403

    other_volunteer = client.post(
        f"/api/incidents/{created['id']}/resolve",
        json={},
        headers={"Authorization": "Dev volunteer:other-vol"},
    )
    assert other_volunteer.status_code == 403

    assigned_volunteer = client.post(
        f"/api/incidents/{created['id']}/resolve",
        json={},
        headers={"Authorization": "Dev volunteer:volunteer-1"},
    )
    assert assigned_volunteer.status_code == 200
    assert assigned_volunteer.json()["status"] == "resolved"
    assert _audit_actions(created["id"])["resolve"] == "volunteer-1:unverified"


def test_accept_and_reject_reject_anonymous_responder_name_and_reporter_role():
    created = _create()
    tid = created["id"]
    for action in ("accept", "reject"):
        anon = client.post(f"/api/incidents/{tid}/{action}", json={"responder_name": "spoofed-vol"})
        assert anon.status_code == 401
        reporter = client.post(
            f"/api/incidents/{tid}/{action}",
            json={"responder_name": "spoofed-vol"},
            headers={"Authorization": "Dev reporter:rep-1"},
        )
        assert reporter.status_code == 403


def test_exact_coordinates_require_volunteer_role_even_if_actor_id_matches():
    from backend.app.presence import coordinates

    ticket = {"id": "t-coord", "accepted_by": "shared-id", "reporter_ref": "owner-1"}
    spoofed_reporter = {"role": "reporter", "id": "shared-id"}
    assigned_volunteer = {"role": "volunteer", "id": "shared-id"}
    assert coordinates.may_view_exact(spoofed_reporter, ticket) is False
    assert coordinates.may_view_exact(assigned_volunteer, ticket) is True
