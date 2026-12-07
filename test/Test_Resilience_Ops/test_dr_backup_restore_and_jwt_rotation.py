"""Tests for Dual-Key JWT kid rotation, tombstone replay, and encrypted R2 backup/restore drill."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
import hashlib
from pathlib import Path
from typing import Any

import httpx
import jwt
import pytest

from backend.app import auth_service, config, main
from backend.app.auth.tokens import build_auth_payload, decode_access_claims, decode_jit_jti, encode_jit_token
from backend.app.security_guard.ephemeral_tokens import issue_scoped_url_token, verify_scoped_url_token
from backend.app.security_guard.http_policies import assert_production_security_invariants
from backend.scripts.ops.backup_postgres_r2 import run_postgres_backup
from backend.scripts.ops.r2_ops_client import BackupR2Config, R2BackupClient
from backend.scripts.ops.replay_tombstones import replay_tombstones_sqlite
from backend.scripts.ops.restore_drill import run_restore_drill


def test_dual_key_jwt_kid_rotation_and_scoped_url_token_overlap(monkeypatch: pytest.MonkeyPatch) -> None:
    secret_v1 = "v1-super-secret-jwt-key-minimum-32-chars-aaaa"
    secret_v2 = "v2-super-secret-jwt-key-minimum-32-chars-bbbb"
    base_cfg = config.get_settings()

    cfg_v1 = base_cfg.model_copy(
        update={
            "auth_jwt_secret": config.SecretStr(secret_v1),
            "auth_jwt_key_id": "v1",
            "auth_jwt_previous_secret": config.SecretStr(""),
            "auth_jwt_previous_key_id": "",
        }
    )
    monkeypatch.setattr("backend.app.auth.tokens.get_settings", lambda: cfg_v1)
    monkeypatch.setattr("backend.app.security_guard.ephemeral_tokens.get_settings", lambda: cfg_v1)

    user = auth_service.auth_service.get_user("usr_wahibjosh")
    assert user is not None
    admin = next(u for u in auth_service.auth_service.list_public_users() if u["role"] == "admin")

    tok_v1 = build_auth_payload(user)["access_token"]
    assert jwt.get_unverified_header(tok_v1)["kid"] == "v1"
    jit_v1_payload, jit_v1_jti = encode_jit_token(admin)
    assert jwt.get_unverified_header(jit_v1_payload["jit_token"])["kid"] == "v1"
    scoped_v1 = issue_scoped_url_token(user_id=user["id"], role=user["role"], scope="media")["token"]

    # Legacy pre-kid token signed with v1 secret
    legacy_tok = jwt.encode(
        {"sub": user["id"], "role": user["role"], "exp": 4102444800, "jti": "legacy-jti"},
        secret_v1,
        algorithm="HS256",
    )

    # Rotate active key to v2 while keeping v1 as previous key
    cfg_v2 = base_cfg.model_copy(
        update={
            "auth_jwt_secret": config.SecretStr(secret_v2),
            "auth_jwt_key_id": "v2",
            "auth_jwt_previous_secret": config.SecretStr(secret_v1),
            "auth_jwt_previous_key_id": "v1",
        }
    )
    monkeypatch.setattr("backend.app.auth.tokens.get_settings", lambda: cfg_v2)
    monkeypatch.setattr("backend.app.security_guard.ephemeral_tokens.get_settings", lambda: cfg_v2)

    tok_v2 = build_auth_payload(user)["access_token"]
    assert jwt.get_unverified_header(tok_v2)["kid"] == "v2"
    assert decode_access_claims(tok_v2) is not None
    assert decode_access_claims(tok_v1) is not None
    assert decode_access_claims(legacy_tok) is not None
    assert decode_jit_jti(jit_v1_payload["jit_token"], admin["id"]) == jit_v1_jti
    assert verify_scoped_url_token(scoped_v1, expected_scopes=("media",)) is not None

    # Unknown kid must fail immediately
    bad_kid_tok = jwt.encode(
        {"sub": user["id"], "exp": 4102444800},
        secret_v2,
        algorithm="HS256",
        headers={"kid": "v999"},
    )
    assert decode_access_claims(bad_kid_tok) is None

    # Production invariant rejects identical active & previous keys
    bad_prod = cfg_v2.model_copy(
        update={
            "app_env": "production",
            "serve_public_web": False,
            "serve_docs_on_public": False,
            "otp_dev_hint_enabled": False,
            "admin_credential_secret": config.SecretStr("prod-admin-cred-secret-at-least-24-chars"),
            "trusted_proxies": "127.0.0.1",
            "auth_jwt_previous_secret": config.SecretStr(secret_v2),
            "auth_jwt_previous_key_id": "v2",
        }
    )
    with pytest.raises(RuntimeError, match="AUTH_JWT_PREVIOUS_SECRET"):
        assert_production_security_invariants(bad_prod)


def test_tombstone_replay_prevents_post_restore_resurrection_idempotently(tmp_path: Path) -> None:
    db_path = tmp_path / "restored.sqlite3"
    main.configure_state_store(db_path)
    store = main._state_store
    assert store is not None
    conn = store._connect()
    with conn:
        conn.execute(
            "INSERT INTO users (id, username, display_name, password_hash, email, role, verified) "
            "VALUES ('usr_gone_1', 'gone1', 'Gone One', 'hash', 'gone1@example.com', 'reporter', 1), "
            "('usr_gone_2', 'gone2', 'Gone Two', 'hash', 'gone2@example.com', 'volunteer', 1), "
            "('usr_keep', 'keep', 'Keep Active', 'hash', 'keep@example.com', 'reporter', 1)"
        )
        conn.execute(
            "INSERT INTO user_presence (user_id, username, display_name, role, latitude, longitude, location_source, updated_at, updated_epoch, is_online) "
            "VALUES ('usr_gone_1', 'gone1', 'Gone One', 'reporter', -6.36, 106.82, 'gps', '2026-04-01T00:00:00Z', 1000, 1)"
        )

    external_ledger = [
        {
            "user_id": "usr_gone_1",
            "email_sha256": hashlib.sha256(b"gone1@example.com").hexdigest(),
            "deleted_at": "2026-04-02T00:00:00+00:00",
            "reason": "self_delete",
            "actor": "self",
        },
        {
            # Different ID in tombstone, matched by email_sha256
            "user_id": "usr_gone_2_alt",
            "email_sha256": hashlib.sha256(b"gone2@example.com").hexdigest(),
            "deleted_at": "2026-04-02T01:00:00+00:00",
            "reason": "admin_delete",
            "actor": "admin",
        },
    ]

    first = replay_tombstones_sqlite(db_path, external_ledger=external_ledger)
    assert first["ok"] is True
    assert first["purged_users"] == 2
    assert first["replayed_tombstones"] == 2

    remaining_users = {u["id"] for u in store.load_users()}
    assert "usr_keep" in remaining_users
    assert "usr_gone_1" not in remaining_users
    assert "usr_gone_2" not in remaining_users
    assert store.load_presence() == []

    # Re-running replay is idempotent
    second = replay_tombstones_sqlite(db_path, external_ledger=external_ledger)
    assert second["purged_users"] == 0
    assert second["replayed_tombstones"] == 2


def test_encrypted_backup_r2_upload_prune_and_restore_drill_roundtrip() -> None:
    now = datetime(2026, 4, 15, 2, 0, tzinfo=UTC)
    old_ts = (now - timedelta(days=45)).strftime("%Y-%m-%dT%H:%M:%SZ")
    bucket_objects: dict[str, tuple[bytes, str]] = {
        "backups/postgres/commensys-20260201T020000Z.sql.gz.age": (b"old-dump", old_ts),
    }

    def _r2_handler(request: httpx.Request) -> httpx.Response:
        path = request.url.path.lstrip("/")
        if request.method == "GET" and "list-type=2" in str(request.url.query):
            items = "".join(
                f"<Contents><Key>{k}</Key><LastModified>{ts}</LastModified></Contents>"
                for k, (_, ts) in bucket_objects.items()
            )
            xml = f'<?xml version="1.0"?><ListBucketResult>{items}</ListBucketResult>'
            return httpx.Response(200, content=xml.encode("utf-8"))
        key = path.split("/", 1)[1] if "/" in path else path
        if request.method == "PUT":
            bucket_objects[key] = (request.content, now.strftime("%Y-%m-%dT%H:%M:%SZ"))
            return httpx.Response(200)
        if request.method == "GET":
            if key not in bucket_objects:
                return httpx.Response(404)
            return httpx.Response(200, content=bucket_objects[key][0])
        if request.method == "DELETE":
            bucket_objects.pop(key, None)
            return httpx.Response(204)
        return httpx.Response(405)

    cfg = BackupR2Config(
        endpoint="https://acct123.r2.cloudflarestorage.com",
        bucket="commensys-backups",
        access_key_id="AKIA_TEST",
        secret_access_key="SECRET_TEST_KEY",
    )
    sample_sql = b"-- Commensys SQL dump\nSELECT 1;\n"
    sample_tombstones = [{"user_id": "usr_t1", "email_sha256": "abc", "reason": "self_delete", "actor": "self"}]

    # Reversible marker transform for offline deterministic unit test
    def _fake_encrypt(raw: bytes, pub: str) -> bytes:
        assert pub.startswith("age1")
        return b"AGEENC:" + raw

    def _fake_decrypt(ct: bytes, sec: str) -> bytes:
        assert sec == "AGE-SECRET-KEY-TEST"
        assert ct.startswith(b"AGEENC:")
        return ct[len(b"AGEENC:") :]

    restored_sql_holder: list[bytes] = []
    replayed_holder: list[list[dict[str, Any]]] = []

    with R2BackupClient(cfg, transport=httpx.MockTransport(_r2_handler)) as client:
        backup_res = run_postgres_backup(
            dsn="postgresql://user:pass@127.0.0.1:5432/commencys",
            age_public_key="age1testpublicrecipientkey",
            r2_client=client,
            retention_days=30,
            now=now,
            dump_fn=lambda _dsn: sample_sql,
            encrypt_fn=_fake_encrypt,
            export_tombstones_fn=lambda _dsn: sample_tombstones,
        )
        assert backup_res["ok"] is True
        assert backup_res["pruned_keys"] == ["backups/postgres/commensys-20260201T020000Z.sql.gz.age"]
        assert "backups/postgres/tombstones-latest.json.age" in bucket_objects

        drill_res = run_restore_drill(
            target_dsn="postgresql://commencys:pass@127.0.0.1:5432/drill",
            age_secret_key="AGE-SECRET-KEY-TEST",
            r2_client=client,
            decrypt_fn=_fake_decrypt,
            restore_sql_fn=lambda _dsn, sql: restored_sql_holder.append(sql),
            migrate_fn=lambda _dsn: ["013_pdp_tombstones_and_consent.sql"],
            replay_fn=lambda _dsn, ext: (
                replayed_holder.append(ext) or {"ok": True, "replayed_tombstones": len(ext), "purged_users": 0}
            ),
            smoke_fn=lambda _dsn: {
                "server_version": "16.16",
                "postgis_version": "3.3.10",
                "public_table_count": 24,
                "tombstone_count": 1,
                "resurrected_users": 0,
            },
            now=now + timedelta(hours=2),
        )
        assert drill_res["ok"] is True
        assert restored_sql_holder == [sample_sql]
        assert replayed_holder == [sample_tombstones]
        assert drill_res["rpo_hours"] == 2.0
        assert drill_res["rto_seconds"] >= 0.0
        assert drill_res["redis_policy"] == "cache_only_not_restored"

        # Tampered backup ciphertext must be rejected by SHA-256 check
        bkey = str(backup_res["manifest"]["backup_key"])
        bucket_objects[bkey] = (b"TAMPERED", now.strftime("%Y-%m-%dT%H:%M:%SZ"))
        with pytest.raises(RuntimeError, match="SHA-256"):
            run_restore_drill(
                target_dsn="postgresql://commencys:pass@127.0.0.1:5432/drill",
                age_secret_key="AGE-SECRET-KEY-TEST",
                r2_client=client,
                decrypt_fn=_fake_decrypt,
                restore_sql_fn=lambda _dsn, _sql: None,
                migrate_fn=lambda _dsn: [],
                replay_fn=lambda _dsn, _ext: {},
                smoke_fn=lambda _dsn: {},
            )

