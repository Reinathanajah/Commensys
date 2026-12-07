from __future__ import annotations

import base64
from pathlib import Path

import httpx

from backend.app.config import get_settings
from backend.app.media.r2_adapter import build_sigv4_headers, normalize_r2_endpoint, set_r2_transport_for_tests
from backend.app.media.retention import purge_expired_incident_media
from backend.app.media.storage import delete_media_by_url, resolve_media_file, save_base64_media
from backend.app.persistence.postgres.spatial_queries import pg_find_dbscan_candidates, pg_find_nearby_presence
from backend.app.persistence.postgres.state_ops import pg_commit_change
from backend.app.persistence.storage import SQLiteStateStore

_PNG_1X1 = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII="
)


def test_r2_endpoint_normalization_and_sigv4_signing() -> None:
    ep = normalize_r2_endpoint("https://acct.r2.cloudflarestorage.com/commencys-media/", "commencys-media")
    assert ep == "https://acct.r2.cloudflarestorage.com"
    url, headers = build_sigv4_headers(
        method="PUT",
        endpoint="https://acct.r2.cloudflarestorage.com/commencys-media",
        bucket="commencys-media",
        object_key="media/photo/abc.png",
        access_key="AKID",
        secret_key="SECRET",
        payload=_PNG_1X1,
        content_type="image/png",
    )
    assert url == "https://acct.r2.cloudflarestorage.com/commencys-media/media/photo/abc.png"
    assert headers["Authorization"].startswith("AWS4-HMAC-SHA256 Credential=AKID/")
    assert "x-amz-date" in headers and "x-amz-content-sha256" in headers


def test_r2_upload_hydrate_and_retention_delete_roundtrip(isolated_state: Path, tmp_path: Path, monkeypatch) -> None:
    remote: dict[str, bytes] = {}
    calls: list[tuple[str, str]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        calls.append((request.method, str(request.url)))
        key = request.url.path
        if request.method == "PUT":
            remote[key] = request.content
            return httpx.Response(200)
        if request.method == "GET":
            return httpx.Response(200, content=remote[key]) if key in remote else httpx.Response(404)
        if request.method == "DELETE":
            remote.pop(key, None)
            return httpx.Response(204)
        return httpx.Response(405)

    monkeypatch.setenv("R2_API_ENDPOINT", "https://acct.r2.cloudflarestorage.com/commensys-media")
    monkeypatch.setenv("R2_BUCKET_NAME", "commensys-media")
    monkeypatch.setenv("R2_ACCESS_KEY_ID", "test-ak")
    monkeypatch.setenv("R2_SECRET_ACCESS_KEY", "test-sk")
    get_settings.cache_clear()
    set_r2_transport_for_tests(httpx.MockTransport(_handler))
    from backend.app.media.storage import bind_media_blob_store
    try:
        store = SQLiteStateStore(tmp_path / "r2.sqlite3")
        bind_media_blob_store(store)
        media_dir = tmp_path / "media_cache"
        stored = save_base64_media(
            data_b64=base64.b64encode(_PNG_1X1).decode(),
            mime_type="image/png",
            kind="photo",
            media_dir=media_dir,
        )
        entry = store.load_media_entry(stored.media_id)
        assert entry is not None and entry["storage_provider"] == "cloudflare_r2"
        assert entry["data"] == b""
        assert entry["object_key"] == f"media/photo/{stored.media_id}.png"
        assert len(remote) == 1

        # Simulate container restart / ephemeral disk wipe -> resolve_media_file rehydrates from R2
        stored.path.unlink()
        hydrated_path, mime = resolve_media_file(stored.media_id, media_dir=media_dir)
        assert mime == "image/png"
        assert hydrated_path.read_bytes() == _PNG_1X1

        # Retention sweep & direct delete clean R2 object as well as local + DB metadata
        purge_expired_incident_media(
            [{"id": "inc-old", "status": "resolved", "resolved_at": "2020-01-01T00:00:00+00:00", "photo_url": stored.url}],
            media_dir=media_dir,
            blob_store=store,
            retention_hours=1.0,
        )
        assert remote == {}
        assert store.load_media_entry(stored.media_id) is None
        delete_media_by_url(stored.url, media_dir=media_dir)
    finally:
        bind_media_blob_store(None)
        set_r2_transport_for_tests(None)
        get_settings.cache_clear()


def test_postgres_spatial_queries_and_003_migration_contract() -> None:
    sql_003 = Path("backend/migrations/003_spatial_and_r2.sql").read_text(encoding="utf-8")
    assert "user_presence" in sql_003 and "GIST" in sql_003 and "media_blobs" in sql_003
    assert "DROP NOT NULL" in sql_003

    queries: list[tuple[str, tuple | None]] = []

    class _Tx:
        def __enter__(self): return self
        def __exit__(self, *a): return False

    class _Cur:
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def execute(self, sql, params=None): queries.append((" ".join(sql.split()), params))
        def fetchall(self): return []

    class _Conn:
        def transaction(self): return _Tx()
        def cursor(self): return _Cur()
        def execute(self, sql, params=None): queries.append((" ".join(sql.split()), params))

    conn = _Conn()
    pg_find_nearby_presence(conn, latitude=-6.364, longitude=106.828, radius_m=5000.0)
    pg_find_dbscan_candidates(conn, latitude=-6.364, longitude=106.828, radius_m=500.0)
    pg_commit_change(
        conn,
        "t-idem",
        {"id": "t-idem", "latitude": -6.364, "longitude": 106.828, "offers": []},
        {"incident_id": "t-idem", "actor": "sys", "action": "create", "at": "2026-11-15T00:00:00+00:00"},
        idempotency_key="client-ignored",
        idempotency_value=("reqhash1", "t-idem", 1800000000.0),
    )
    all_sql = "\n".join(s for s, _ in queries)
    assert "ST_DWithin" in all_sql
    assert "updated_at >=" in all_sql and "last_seen_at" not in all_sql
    assert "('resolved', 'cancelled')" in all_sql and "'archived'" not in all_sql
    assert "ON CONFLICT (request_hash) DO UPDATE" in all_sql
    assert "DELETE FROM public.sos_idempotency WHERE expires_at <= now()" in all_sql


def test_r2_audit_archive_catalog_and_clean_local_media_cloud_mode(tmp_path: Path, monkeypatch) -> None:
    from backend.app.audit.archiver import archive_expired_audit_logs, load_audit_catalog, read_audit_archive_dump

    remote: dict[str, bytes] = {}

    def _handler(request: httpx.Request) -> httpx.Response:
        key = request.url.path
        if request.method == "PUT":
            remote[key] = request.content
            return httpx.Response(200)
        if request.method == "GET":
            return httpx.Response(200, content=remote[key]) if key in remote else httpx.Response(404)
        return httpx.Response(405)

    monkeypatch.setenv("MEDIA_STORAGE_BACKEND", "cloudflare_r2")
    monkeypatch.setenv("R2_API_ENDPOINT", "https://acct.r2.cloudflarestorage.com/commensys-media")
    monkeypatch.setenv("R2_BUCKET_NAME", "commensys-media")
    monkeypatch.setenv("R2_ACCESS_KEY_ID", "test-ak")
    monkeypatch.setenv("R2_SECRET_ACCESS_KEY", "test-sk")
    monkeypatch.setenv("AUDIT_ARCHIVE_DIR", "")
    monkeypatch.setenv("STATE_DIR", str(tmp_path / "ephemeral_state"))
    get_settings.cache_clear()
    set_r2_transport_for_tests(httpx.MockTransport(_handler))
    try:
        cfg = get_settings()
        stored = save_base64_media(data_b64=base64.b64encode(_PNG_1X1).decode(), mime_type="image/png", kind="photo")
        assert not stored.path.exists()
        assert any(k.endswith(f"/media/photo/{stored.media_id}.png") for k in remote)

        arch_dir = tmp_path / "cloud_archive_absent"
        arch = archive_expired_audit_logs(
            [{"seq": 1, "incident_id": "inc-cloud", "actor": "wahibjosh", "action": "SOS_DIAJUKAN", "at": "2020-01-01T00:00:00Z"}],
            archive_dir=arch_dir,
            retention_days=7.0,
            settings=cfg,
        )
        assert arch["archived_count"] == 1
        assert str(arch["dump_file"]).startswith("r2://audit_archive/")
        assert not (arch_dir / "catalog.json").exists()
        assert any(k.endswith("/audit_archive/catalog.json") for k in remote)

        cat = load_audit_catalog(arch_dir, settings=cfg)
        assert len(cat["catalog"]) == 1
        dumped = read_audit_archive_dump(arch_dir, arch["archive_id"], settings=cfg)
        assert dumped is not None and dumped["entry_count"] == 1
    finally:
        set_r2_transport_for_tests(None)
        get_settings.cache_clear()


def test_serialize_participants_syncs_relations_once_and_cluster_sync_skips_login_sec_audit(monkeypatch) -> None:
    import asyncio
    from types import SimpleNamespace
    from backend.app.cache import canonical_fallback_store
    from backend.app.calls import serialize_event_participants
    from backend.app.runtime import cluster_sync

    calls = {"blocks": 0, "mutes": 0, "loads": 0, "sec": 0}
    prev_store = canonical_fallback_store._store_ref
    class _FakeStore:
        def load_user_blocks(self): calls["blocks"] += 1; return [("usr_v0", "usr_rep")]
        def load_user_mutes(self): calls["mutes"] += 1; return []
        def load_user_timezones(self): return {}
        def load_security_audit(self): calls["sec"] += 1; return []
        def read_watermark(self): return (5, 2, 1, 3, calls["sec"] + 10, 100)
        def load(self): calls["loads"] += 1; return ({}, [], {})

    fake = _FakeStore()
    canonical_fallback_store.bind_relations_store(fake)
    calls["blocks"] = calls["mutes"] = 0
    try:
        rt = SimpleNamespace(list_incidents=lambda: [])
        ticket = {
            "id": "EVT-BATCH-1", "status": "accepted", "reporter_ref": "usr_rep",
            "accepted_volunteer_ids": [f"usr_v{i}" for i in range(5)], "latitude": -6.36, "longitude": 106.82,
        }
        payload = serialize_event_participants(rt, ticket, viewer={"id": "usr_v0", "role": "volunteer"})
        assert payload["event_id"] == "EVT-BATCH-1"
        assert calls["blocks"] == 1 and calls["mutes"] == 1

        monkeypatch.delenv("PYTEST_CURRENT_TEST", raising=False)
        cluster_sync._LAST_WATERMARK = (5, 2, 1, 3, 9, 100)
        cluster_sync._LAST_CHECK_AT = 0.0
        settings = SimpleNamespace(resolved_state_backend="postgres", redis_pubsub_enabled=False)
        res = asyncio.run(cluster_sync.sync_cluster_if_stale(fake, settings, {}, min_interval_s=0.0))
        assert res is False and calls["loads"] == 0 and calls["sec"] == 1
    finally:
        canonical_fallback_store.bind_relations_store(prev_store)
        cluster_sync.invalidate_cluster_sync_cache()
