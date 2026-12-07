# Adapter PostgreSQL diuji pada pemetaan barisnya, bukan pada jaringan.
#
# Docker tidak tersedia di mesin pengembangan ini, jadi tidak ada PostGIS lokal yang bisa
# dinyalakan. Menunggu Docker berarti bagian kode ini tidak pernah diuji sama sekali —
# padahal di sinilah satu kesalahan nyata pernah terjadi: `incidents` tidak punya kolom
# `offers` maupun `offered_to`, sehingga seluruh penawaran tugas hilang setiap proses
# dimulai ulang dan `offered_to` — yang menentukan siapa yang berhak menerima laporan —
# ikut kosong.
#
# Karena itu koneksi ke server diganti tiruan yang mengembalikan baris sungguhan berbentuk
# apa adanya dari psycopg. Yang diuji adalah kode adapter yang sesungguhnya, termasuk
# urutan penulisan yang menjaga foreign key.
#
# Uji sambungan ke server sungguhan ada di bagian bawah, dan sengaja hanya membaca.
import os

import pytest

from backend.app.persistence.postgres_store import PostgresStateStore
from backend.app.persistence.storage import StateStorageError

# Cursor tiruan mengenali kueri dari tabel yang disebutnya, bukan dari urutan pemanggilan.
# Urutan dapat berubah tanpa membuat tes gagal karena alasan yang salah.
_SELECTORS = (
    ("from public.incidents", "incidents"),
    ("from public.audit_log", "audit"),
    ("from public.sos_idempotency", "idempotency"),
    ("from public.assignment_offers", "offers"),
)


def _normalise(sql):
    return " ".join(sql.split()).lower()


class _Result:
    # `ping()` hanya memanggil fetchone() pada hasil execute.
    def fetchone(self):
        return (1,)


class _FakeCursor:
    def __init__(self, connection):
        self._connection = connection
        self._rows = []

    def __enter__(self):
        return self

    def __exit__(self, *exc_info):
        return False

    def execute(self, sql, params=None):
        self._connection.calls.append((_normalise(sql), params))
        self._rows = self._connection.rowset(_normalise(sql))
        return self

    def fetchall(self):
        return list(self._rows)


class _FakeTransaction:
    def __enter__(self):
        return self

    def __exit__(self, *exc_info):
        return False


class _FakeConnection:
    # Bentuk yang dituntut adapter: context manager, transaction(), execute(), cursor().

    def __init__(self, **rowset):
        self.rowset_by_table = rowset
        self.calls = []
        self.fail_with = None

    def rowset(self, sql):
        for fragment, table in _SELECTORS:
            if fragment in sql:
                return self.rowset_by_table.get(table, [])
        return []

    def __enter__(self):
        return self

    def __exit__(self, *exc_info):
        return False

    def transaction(self):
        return _FakeTransaction()

    def cursor(self):
        return _FakeCursor(self)

    def execute(self, sql, params=None):
        if self.fail_with is not None:
            raise self.fail_with
        self.calls.append((_normalise(sql), params))
        return _Result()


def _store_with(connection):
    # Koneksi tiruan dipasang langsung supaya tidak ada pool yang dibuka.
    store = PostgresStateStore("postgresql://unused")
    store._connection = lambda: connection
    return store


def _incident_row(**overrides):
    row = {
        "id": "ticket-1",
        "title": "Flooding near the market",
        "description": None,
        "category": "other",
        "severity": "medium",
        "accuracy_m": None,
        "location_source": "manual",
        "reporter_ref": "reporter:unverified",
        "urgency": "P3",
        "urgency_source": "heuristic",
        "status": "stored",
        "accepted_by": None,
        "resolved_at": None,
        "ai_category": None,
        "ai_confidence": None,
        "ai_suggested_urgency": None,
        "ai_urgency_conf": None,
        "needs_review": False,
        "cluster_id": None,
        "created_at": "2026-10-15T10:00:00+00:00",
        "latitude": -6.2,
        "longitude": 106.8,
    }
    row.update(overrides)
    return row


def _offer_row(offer_id, incident_id, volunteer_ref, offered_at):
    return {
        "id": offer_id,
        "incident_id": incident_id,
        "volunteer_ref": volunteer_ref,
        "offered_by": "coordinator:unverified",
        "status": "offered",
        "offered_at": offered_at,
        "responded_at": None,
        "response_note": None,
    }


# --- Pembacaan: pemetaan baris menjadi laporan -------------------------------------------


def test_latitude_and_longitude_come_back_from_the_geometry_column():
    connection = _FakeConnection(incidents=[_incident_row()])
    incidents, _, _ = _store_with(connection).load()

    # Server menyimpan satu kolom `geom`; adapter harus mengembalikannya sebagai dua angka,
    # karena seluruh sisa aplikasi berbicara dalam latitude/longitude.
    assert incidents["ticket-1"]["latitude"] == -6.2
    assert incidents["ticket-1"]["longitude"] == 106.8


def test_offers_are_rebuilt_into_the_incident_they_belong_to():
    connection = _FakeConnection(
        incidents=[_incident_row(), _incident_row(id="ticket-2")],
        offers=[
            _offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:01:00+00:00"),
            _offer_row("offer-2", "ticket-2", "volunteer-9", "2026-10-15T10:02:00+00:00"),
            _offer_row("offer-3", "ticket-1", "volunteer-2", "2026-10-15T10:03:00+00:00"),
        ],
    )
    incidents, _, _ = _store_with(connection).load()

    # Inilah cacat yang pernah terjadi: tanpa langkah ini penawaran hilang saat proses
    # dimulai ulang meski barisnya ada di server.
    assert [offer["id"] for offer in incidents["ticket-1"]["offers"]] == ["offer-1", "offer-3"]
    assert [offer["id"] for offer in incidents["ticket-2"]["offers"]] == ["offer-2"]


def test_offered_to_is_the_most_recent_named_volunteer():
    connection = _FakeConnection(
        incidents=[_incident_row()],
        offers=[
            _offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:01:00+00:00"),
            _offer_row("offer-2", "ticket-1", "volunteer-2", "2026-10-15T10:03:00+00:00"),
        ],
    )
    incidents, _, _ = _store_with(connection).load()

    # Laporan mengarah ke penerima terbaru; inilah yang menentukan siapa yang boleh menerima.
    assert incidents["ticket-1"]["offered_to"] == "volunteer-2"


def test_offered_to_falls_back_past_an_unnamed_offer():
    connection = _FakeConnection(
        incidents=[_incident_row()],
        offers=[
            _offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:01:00+00:00"),
            # Penawaran tanpa penerima tidak membatalkan penawaran sebelumnya.
            _offer_row("offer-2", "ticket-1", None, "2026-10-15T10:03:00+00:00"),
        ],
    )
    incidents, _, _ = _store_with(connection).load()

    assert incidents["ticket-1"]["offered_to"] == "volunteer-1"


def test_incident_without_offers_still_carries_an_empty_offers_key():
    connection = _FakeConnection(incidents=[_incident_row()])
    incidents, _, _ = _store_with(connection).load()

    # Klien tidak boleh menerima dua bentuk berbeda: sebelum dan sesudah proses dimulai ulang.
    assert incidents["ticket-1"]["offers"] == []
    assert incidents["ticket-1"]["offered_to"] is None


def test_idempotency_is_keyed_by_request_hash_not_by_client_key():
    connection = _FakeConnection(
        idempotency=[
            {"ticket_id": "ticket-1", "request_hash": "hash-abc", "expires_at": 1_800_000_000.0}
        ]
    )
    _, _, idempotency = _store_with(connection).load()

    # Tabel server tidak menyimpan kunci idempotensi milik klien, hanya sidik jari isi
    # permintaan. Setelah proses dimulai ulang, percobaan ulang dikenali dari isinya —
    # bukan dari kunci. Perbedaan ini disengaja dan karenanya dikunci di sini.
    assert set(idempotency) == {"hash-abc"}
    assert idempotency["hash-abc"][1] == "ticket-1"


def test_audit_and_incidents_are_read_in_the_same_transaction():
    connection = _FakeConnection(
        incidents=[_incident_row()],
        audit=[{"seq": 1, "incident_id": "ticket-1", "actor": "anonymous", "action": "create",
                "model_version": None, "detail": {}, "at": "2026-10-15T10:00:00+00:00"}],
    )
    _, audit, _ = _store_with(connection).load()

    assert [entry["action"] for entry in audit] == ["create"]
    assert any("repeatable read" in sql for sql, _ in connection.calls)


# --- Penulisan: laporan, audit, penawaran, pengiriman --------------------------------------


def _ticket(offers=None):
    return {**_incident_row(), "offers": offers or []}


def _audit_entry():
    return {
        "incident_id": "ticket-1",
        "actor": "coordinator:unverified",
        "action": "offer",
        "model_version": None,
        "detail": {},
        "at": "2026-10-15T10:05:00+00:00",
    }


def test_offers_are_written_before_their_deliveries():
    connection = _FakeConnection()
    store = _store_with(connection)
    offer = _offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:05:00+00:00")

    store.commit_change(
        "ticket-1",
        _ticket(offers=[offer]),
        _audit_entry(),
        deliveries=[
            {
                "id": "delivery-1",
                "offer_id": "offer-1",
                "channel": "in_app",
                "status": "delivered",
                "attempted_at": "2026-10-15T10:05:00+00:00",
                "delivered_at": "2026-10-15T10:05:00+00:00",
            }
        ],
    )

    written = [sql for sql, _ in connection.calls if "insert into" in sql]
    # notification_deliveries.offer_id menunjuk ke assignment_offers, jadi penawarannya
    # harus lebih dahulu. Urutan ini yang menjaga foreign key, bukan keberuntungan.
    assert written.index(next(sql for sql in written if "assignment_offers" in sql)) < written.index(
        next(sql for sql in written if "notification_deliveries" in sql)
    )


def test_geometry_is_written_longitude_then_latitude():
    connection = _FakeConnection()
    offer = _offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:05:00+00:00")

    _store_with(connection).commit_change("ticket-1", _ticket(offers=[offer]), _audit_entry())

    incident_insert = next(
        params for sql, params in connection.calls if "insert into public.incidents" in sql
    )
    # ST_MakePoint menerima longitude lebih dahulu. Tertukar di sini menempatkan laporan
    # di belahan dunia yang lain tanpa satu pun galat muncul.
    assert list(incident_insert[-2:]) == [106.8, -6.2]


def test_delivery_without_a_delivered_at_is_still_written():
    connection = _FakeConnection()
    offer = _offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:05:00+00:00")

    # Percobaan yang belum berhasil tetap dicatat; itulah gunanya kolom delivered_at kosong.
    _store_with(connection).commit_change(
        "ticket-1",
        _ticket(offers=[offer]),
        _audit_entry(),
        deliveries=[
            {
                "id": "delivery-1",
                "offer_id": "offer-1",
                "channel": "in_app",
                "status": "no_recipient",
                "attempted_at": "2026-10-15T10:05:00+00:00",
            }
        ],
    )

    delivery_insert = next(
        params for sql, params in connection.calls if "notification_deliveries" in sql
    )
    assert delivery_insert[-1] is None


def test_a_storage_failure_is_reported_as_a_storage_error():
    connection = _FakeConnection()
    connection.fail_with = RuntimeError("gateway closed the connection")

    with pytest.raises(StateStorageError):
        _store_with(connection).commit_change(
            "ticket-1",
            _ticket(offers=[_offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:05:00+00:00")]),
            _audit_entry(),
        )

    # Kegagalan penyimpanan dilaporkan sebagai galat penyimpanan, bukan sebagai galat tak
    # terduga — main.py memetakannya menjadi 503, bukan 500. Yang menjamin transaksinya
    # benar-benar utuh adalah `conn.transaction()` di server, bukan tes ini.
    assert connection.calls == []


def test_client_idempotency_key_is_never_written_to_the_server():
    connection = _FakeConnection()
    offer = _offer_row("offer-1", "ticket-1", "volunteer-1", "2026-10-15T10:05:00+00:00")

    _store_with(connection).commit_change(
        "ticket-1",
        _ticket(offers=[offer]),
        _audit_entry(),
        idempotency_key="client-key-abc",
        idempotency_value=("hash-abc", "ticket-1", 1_800_000_000.0),
    )

    idempotency_insert = next(
        (sql, params) for sql, params in connection.calls if "sos_idempotency" in sql
    )
    # Tabelnya tidak punya kolom untuk kunci klien. Yang tersimpan adalah hash isi permintaan,
    # sehingga kunci itu tidak boleh muncul di pernyataan INSERT.
    assert "client_key" not in idempotency_insert[0]
    assert "client-key-abc" not in idempotency_insert[1]


# --- Uji sambungan sungguhan (opsional, hanya membaca) -------------------------------------
#
# Diaktifkan hanya bila COMMENCYS_TEST_DATABASE_URL diisi. Uji ini sengaja **hanya membaca**:
# DSN-nya menunjuk basis data sungguhan, dan basis data itu dipakai bersama. Menulis ke sana
# dari rangkaian tes akan meninggalkan baris yang tidak dapat dibersihkan oleh peran aplikasi,
# yang justru masalah yang sudah ada di server.
#
# Yang dibuktikan uji ini bukan logika — itu sudah diuji di atas — melainkan bahwa skema di
# server masih cocok dengan kueri adapter: nama kolom, fungsi geometri, dan nama tabel.
#
# Gerbang ini dibaca dari `os.environ`, bukan dari Settings. Akibatnya menulis
# `COMMENCYS_TEST_DATABASE_URL` ke `.env` **tidak** mengaktifkannya: pydantic-settings
# membaca `.env` ke dalam objek Settings, bukan ke lingkungan proses. Uji ini hanya menyala
# bila seseorang mengekspornya di shell. Itu disengaja — berkas `.env` sudah menunjuk server
# sungguhan, dan uji yang menyala sendiri terhadap server sungguhan adalah persis kesalahan
# yang pernah meninggalkan sisa baris di sana.

_live_dsn = os.environ.get("COMMENCYS_TEST_DATABASE_URL")


@pytest.mark.skipif(
    not _live_dsn, reason="COMMENCYS_TEST_DATABASE_URL is not set; skipping the live check."
)
def test_live_database_answers_and_matches_the_adapter_schema():
    store = PostgresStateStore(_live_dsn)

    store.ping()
    incidents, audit, idempotency = store.load()

    # Bila ada kolom yang berganti nama di server, atau ST_Y/ST_X tidak tersedia, `load()`
    # akan melempar StateStorageError di sini alih-alih gagal diam-diam saat produksi.
    assert isinstance(incidents, dict)
    assert isinstance(audit, list)
    assert isinstance(idempotency, dict)
    for incident in incidents.values():
        # Setiap laporan yang dibaca harus membawa kedua kunci ini, apa pun isinya.
        assert "offers" in incident
        assert "offered_to" in incident
