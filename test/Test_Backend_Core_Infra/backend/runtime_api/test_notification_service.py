# Pengiriman penawaran tugas diuji pada batas yang paling mudah dilanggar:
# status "terkirim" tidak boleh disamakan dengan dibaca, diterima, atau dikerjakan.
#
# Berkas ini juga mengunci apa yang **tidak** boleh terjadi — menyiarkan penawaran ke
# semua orang ketika penerimanya tidak ditentukan. Penawaran membawa lokasi laporan,
# jadi penerima yang tidak disebut namanya bukan penerima.
import pytest

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.realtime import offer_sync as notification_service

client = TestClient(main.app)


def _create(title="Medical"):
    return client.post(
        "/api/incidents",
        json={
            "title": title,
            "category": "medical",
            "latitude": -6.2,
            "longitude": 106.8,
            "location_source": "manual",
        },
    ).json()


def test_offer_names_the_recipient_and_records_one_delivery():
    created = _create()
    response = client.post(
        f"/api/incidents/{created['id']}/offer",
        json={"volunteer_ref": "volunteer-1", "note": "Closest to the location"},
    )

    assert response.status_code == 200
    body = response.json()
    assert body["offered_to"] == "volunteer-1"
    assert body["offer"]["volunteer_ref"] == "volunteer-1"
    assert body["notification_channel"] == notification_service.CHANNEL_IN_APP
    assert body["notification_status"] == notification_service.DELIVERY_DELIVERED
    assert body["notification_delivered"] is True


def test_delivery_row_is_written_to_storage_in_the_same_transaction():
    created = _create()
    client.post(
        f"/api/incidents/{created['id']}/offer",
        json={"volunteer_ref": "volunteer-1"},
    )

    # Baris pengiriman harus benar-benar ada di penyimpanan, bukan hanya pada respons.
    # Membaca berkasnya langsung adalah satu-satunya cara memeriksanya: tidak ada rute yang
    # menyajikan riwayat pengiriman, dan memang tidak seharusnya ada — klien tidak perlu
    # tahu, sedangkan riwayatnya tetap harus tersimpan.
    store = main._require_store()
    _, _, _ = store.load()
    with store._lock:
        rows = store._connect().execute(
            "SELECT offer_id, channel, status, delivered_at FROM notification_deliveries"
        ).fetchall()

    assert len(rows) == 1
    assert rows[0]["channel"] == notification_service.CHANNEL_IN_APP
    assert rows[0]["status"] == notification_service.DELIVERY_DELIVERED
    assert rows[0]["delivered_at"] is not None
    assert rows[0]["offer_id"] == client.get(f"/api/incidents/{created['id']}").json()["offers"][0]["id"]


def test_offer_without_a_named_volunteer_delivers_to_nobody():
    created = _create()
    response = client.post(f"/api/incidents/{created['id']}/offer", json={"note": "Needs a volunteer"})

    assert response.status_code == 200
    body = response.json()
    # Penerima tidak ditentukan, jadi tidak ada yang dikirimi. Menebaknya menjadi
    # "semua relawan" akan mengirim lokasi laporan ke pihak yang tidak memintanya.
    assert body["notification_status"] == notification_service.DELIVERY_NO_RECIPIENT
    assert body["notification_delivered"] is False
    assert body["offer"]["volunteer_ref"] is None


def test_delivery_status_is_not_acceptance():
    created = _create()
    client.post(
        f"/api/incidents/{created['id']}/offer",
        json={"volunteer_ref": "volunteer-1"},
    )
    stored = client.get(f"/api/incidents/{created['id']}").json()

    # Terkirim bukan diterima. Laporan tetap menunggu keputusan relawan itu sendiri.
    assert stored["status"] == "acknowledged"
    assert stored["accepted_by"] is None


def test_volunteer_task_queue_shows_the_offered_incident():
    created = _create()
    client.post(
        f"/api/incidents/{created['id']}/offer",
        json={"volunteer_ref": "volunteer-1"},
    )

    offered = client.get(
        "/api/volunteer/tasks", headers={"Authorization": "Dev volunteer:volunteer-1"}
    )
    other = client.get(
        "/api/volunteer/tasks", headers={"Authorization": "Dev volunteer:volunteer-2"}
    )

    # Kanal in_app berarti penawaran muncul pada antrean relawan yang dituju — dan
    # hanya pada antrean itu.
    assert created["id"] in {ticket["id"] for ticket in offered.json()}
    assert created["id"] not in {ticket["id"] for ticket in other.json()}


def test_reoffering_keeps_the_earlier_delivery_row():
    created = _create()
    client.post(
        f"/api/incidents/{created['id']}/offer", json={"volunteer_ref": "volunteer-1"}
    )
    client.post(
        f"/api/incidents/{created['id']}/offer", json={"volunteer_ref": "volunteer-2"}
    )

    store = main._require_store()
    with store._lock:
        rows = store._connect().execute(
            "SELECT offer_id FROM notification_deliveries"
        ).fetchall()

    # Riwayat pengiriman tidak ditimpa: dua penawaran berarti dua baris.
    assert len(rows) == 2
    assert len({row["offer_id"] for row in rows}) == 2
    # Dan laporan mengarah ke penerima yang terbaru.
    assert client.get(f"/api/incidents/{created['id']}").json()["offered_to"] == "volunteer-2"


@pytest.mark.parametrize(
    "forbidden_status",
    ["read", "accepted", "resolved", "acknowledged"],
)
def test_channel_never_reports_a_volunteer_side_event(forbidden_status):
    # Kanal pengiriman hanya tahu bahwa penawaran tersedia. Ia tidak boleh menyatakan
    # apa pun tentang dibaca, diterima, atau diselesaikan.
    incident = {"id": "ticket-1", "offered_to": "volunteer-1", "offers": [{"id": "offer-1"}]}

    import asyncio

    recipients = asyncio.run(notification_service.select_recipients(incident))
    delivery = asyncio.run(notification_service.publish_assignment(incident, recipients))

    assert delivery["status"] != forbidden_status
    for row in delivery["deliveries"]:
        assert row["status"] == notification_service.DELIVERY_DELIVERED
