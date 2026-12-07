"""Unit tests for Neon API DSN resolution, idempotent migration tracking, 005 parity, & email readiness."""

from __future__ import annotations

import hashlib
from pathlib import Path

import httpx
import pytest

from backend.app.auth.email_mailer import evaluate_email_readiness, resolve_sender_address
from backend.app.config import Settings
from backend.scripts import apply_migrations as mig_mod
from backend.scripts.neon_dsn import collect_api_key_flags, resolve_neon_migration_dsn

ROOT = Path(__file__).resolve().parents[4]


def test_resolve_neon_migration_dsn_matches_pooler_host_and_hides_secrets() -> None:
    def _handler(request: httpx.Request) -> httpx.Response:
        assert request.headers["Authorization"] == "Bearer napi_secret_token_999"
        path = request.url.path
        if path == "/api/v2/projects":
            return httpx.Response(200, json={"projects": [{"id": "proj-other", "name": "other"}, {"id": "proj-comm", "name": "commensys"}]})
        if path == "/api/v2/projects/proj-comm/endpoints":
            return httpx.Response(200, json={"endpoints": [{"branch_id": "br-main", "host": "ep-spring-mouse-123.ap-southeast-1.aws.neon.tech"}]})
        if path == "/api/v2/projects/proj-comm/connection_uri":
            assert request.url.params["role_name"] == "commencys_owner"
            assert request.url.params["database_name"] == "commencys"
            return httpx.Response(200, json={"uri": "postgresql://commencys_owner:secretpass@ep-spring-mouse-123.aws.neon.tech/commencys?sslmode=require"})
        raise AssertionError(f"Unexpected Neon API path: {path}")

    settings = Settings(
        _env_file=None,
        neon_api_key="napi_secret_token_999",
        database_url="postgresql://commencys_app:apppass@ep-spring-mouse-123-pooler.ap-southeast-1.aws.neon.tech/commencys",
    )
    with httpx.Client(transport=httpx.MockTransport(_handler)) as client:
        uri, meta = resolve_neon_migration_dsn(settings, client=client)

    assert uri.startswith("postgresql://commencys_owner:")
    assert meta == {
        "project_id": "proj-comm",
        "project_name": "commensys",
        "branch_id": "br-main",
        "database_name": "commencys",
        "role_name": "commencys_owner",
    }
    assert "secretpass" not in repr(meta)
    flags = collect_api_key_flags(settings)
    assert flags["neon_api_key"] is True and flags["database_url"] is True


def test_apply_migrations_baselines_001_and_skips_matching_checksums(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    m_dir = tmp_path / "migrations"
    m_dir.mkdir()
    (m_dir / "001_initial_schema.sql").write_text("CREATE TABLE public.incidents (id TEXT);", encoding="utf-8")
    (m_dir / "004_survey.sql").write_text("CREATE TABLE IF NOT EXISTS public.user_surveys (user_id TEXT);", encoding="utf-8")
    executed: list[str] = []
    tracked: dict[str, str] = {}

    class _Conn:
        def __enter__(self): return self
        def __exit__(self, *a): return False

        def execute(self, sql: str, params: object = None):
            norm = " ".join(sql.split())
            if "to_regclass('public.incidents')" in norm:
                return type("R", (), {"fetchone": lambda s: (True,)})()
            if "to_regclass('public.schema_migrations')" in norm:
                return type("R", (), {"fetchone": lambda s: (bool(tracked),)})()
            if norm.startswith("SELECT filename, checksum FROM public.schema_migrations"):
                return type("R", (), {"fetchall": lambda s: list(tracked.items())})()
            if norm.startswith("INSERT INTO public.schema_migrations"):
                assert isinstance(params, tuple)
                tracked[params[0]] = params[1]
                return type("R", (), {"fetchone": lambda s: None})()
            if "pg_extension WHERE extname = 'postgis'" in norm:
                return type("R", (), {"fetchone": lambda s: ("3.3.10",)})()
            if norm != "SET search_path TO public" and not norm.startswith("CREATE TABLE IF NOT EXISTS public.schema_migrations"):
                executed.append(norm)
            return type("R", (), {"fetchone": lambda s: None})()

    import psycopg

    monkeypatch.setattr(psycopg, "connect", lambda *a, **kw: _Conn())
    first = mig_mod.apply_migrations("postgresql://u:p@localhost:5432/commencys", migrations_dir=m_dir)
    assert first == ["004_survey.sql"]
    assert "CREATE TABLE public.incidents (id TEXT);" not in executed
    assert tracked["001_initial_schema.sql"] == hashlib.sha256(b"CREATE TABLE public.incidents (id TEXT);\n").hexdigest()

    executed.clear()
    second = mig_mod.apply_migrations("postgresql://u:p@localhost:5432/commencys", migrations_dir=m_dir)
    assert second == [] and executed == []


def test_005_migration_sql_and_email_readiness_sender_normalization() -> None:
    sql_005 = (ROOT / "backend" / "migrations" / "005_schema_parity_and_audit_hardening.sql").read_text(encoding="utf-8")
    for fragment in (
        "CREATE TABLE IF NOT EXISTS public.schema_migrations",
        "ALTER COLUMN voice_duration TYPE TEXT",
        "ALTER COLUMN laya_advice TYPE JSONB",
        "public.reported_accounts ALTER COLUMN reviewed_by DROP NOT NULL",
        "public.security_audit_log ALTER COLUMN actor_id DROP NOT NULL",
        "GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_surveys TO commencys_app",
        "TO commencys_readonly",
    ):
        assert fragment in sql_005

    cfg = Settings(_env_file=None, email_auth_enabled=False, resend_api_key="re_valid_123456", email_from="Commensys<no-reply@commensys.my.id>")
    assert resolve_sender_address(cfg) == "Commensys <no-reply@commensys.my.id>"
    readiness = evaluate_email_readiness(cfg)
    assert readiness["resend_configured"] is True
    assert "RESEND_API_KEY configured" in readiness["detail"]


def test_postgres_load_user_surveys_executes_inside_transaction_for_savepoint() -> None:
    from backend.app.persistence.postgres_store import PostgresStateStore

    events: list[str] = []

    class _Tx:
        def __enter__(self): events.append("tx_enter"); return self
        def __exit__(self, *a): events.append("tx_exit"); return False

    class _Cur:
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def execute(self, sql, params=None): events.append(sql.split()[0])
        def fetchall(self): return []

    class _Conn:
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def transaction(self): return _Tx()
        def cursor(self): return _Cur()
        def execute(self, sql, params=None):
            if "SAVEPOINT" in sql and "tx_enter" not in events:
                raise AssertionError("SAVEPOINT executed outside transaction block (SQLSTATE 25P01)")
            events.append(sql.split()[0])

    store = PostgresStateStore("postgresql://unused")
    store._connection = lambda: _Conn()
    assert store.load_user_surveys() == []
    assert events[0] == "tx_enter" and "tx_exit" in events
