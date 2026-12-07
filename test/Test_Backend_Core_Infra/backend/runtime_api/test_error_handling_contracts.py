"""Regression gates ensuring explicit, observable exception handling across backend/app."""

from __future__ import annotations

import ast
import logging
from pathlib import Path
from typing import Any

import psycopg
import pytest

from backend.app.config import get_settings
from backend.app.persistence.postgres.extended_fields import sync_extended_fields
from backend.app.persistence.postgres.sql_contracts import run_in_savepoint
from backend.app.persistence.postgres_store import PostgresStateStore
from backend.app.persistence.storage import StateStorageError
from backend.app.runtime.store_sync import reload_services_and_store

_REPO_ROOT = Path(__file__).resolve().parents[4]
_APP_DIR = _REPO_ROOT / "backend" / "app"
_MAX_BROAD_EXCEPT_BOUNDARIES = 15


def test_no_bare_or_unmarked_broad_except_in_backend_app() -> None:
    bare_handlers: list[str] = []
    unmarked_handlers: list[str] = []
    marked_boundaries: list[str] = []

    for path in sorted(_APP_DIR.rglob("*.py")):
        lines = path.read_text(encoding="utf-8").splitlines()
        rel = path.relative_to(_REPO_ROOT).as_posix()
        tree = ast.parse("\n".join(lines), filename=rel)
        for node in ast.walk(tree):
            if not isinstance(node, ast.ExceptHandler):
                continue
            if node.type is None:
                bare_handlers.append(f"{rel}:{node.lineno}")
                continue
            if isinstance(node.type, ast.Name) and node.type.id in {"Exception", "BaseException"}:
                end_hdr = node.body[0].lineno - 1 if node.body else node.lineno
                header_txt = "\n".join(lines[node.lineno - 1 : max(node.lineno, end_hdr)])
                if "# broad-except-boundary:" in header_txt:
                    marked_boundaries.append(f"{rel}:{node.lineno}")
                else:
                    unmarked_handlers.append(f"{rel}:{node.lineno}: {lines[node.lineno - 1].strip()}")

    assert bare_handlers == [], f"Bare except handlers forbidden: {bare_handlers}"
    assert unmarked_handlers == [], f"Unmarked broad except handlers forbidden: {unmarked_handlers}"
    assert len(marked_boundaries) <= _MAX_BROAD_EXCEPT_BOUNDARIES, (
        f"Too many # broad-except-boundary handlers ({len(marked_boundaries)}): {marked_boundaries}"
    )


def test_reload_services_and_store_logs_storage_error(caplog: pytest.LogCaptureFixture, isolated_state: Any) -> None:
    class _BrokenStore:
        def load(self) -> Any:
            raise StateStorageError("simulated initial load failure")

    store: dict[str, dict[str, Any]] = {}
    audit_log: list[dict[str, Any]] = []
    idemp: dict[str, tuple[str, str, float]] = {}

    with caplog.at_level(logging.ERROR, logger="commencys.runtime.store_sync"):
        reload_services_and_store(_BrokenStore(), get_settings(), store, audit_log, idemp)

    assert "Initial store load failed" in caplog.text
    assert store == {}


class _DummyConn:
    def __init__(self) -> None:
        self.sqls: list[str] = []

    def execute(self, sql: str, params: Any = ()) -> Any:
        self.sqls.append(sql)
        return self

    def __enter__(self) -> "_DummyConn":
        return self

    def __exit__(self, *args: Any) -> None:
        return None

    def transaction(self) -> "_DummyConn":
        return self


def test_savepoint_and_postgres_store_propagate_logic_bugs() -> None:
    conn = _DummyConn()
    with pytest.raises(KeyError):
        run_in_savepoint(conn, "sp_bug", lambda: {}["missing"])
    assert "SAVEPOINT sp_bug" in conn.sqls
    assert "ROLLBACK TO SAVEPOINT sp_bug" in conn.sqls

    class _FakeDb:
        def connection(self) -> _DummyConn:
            return conn

    pg_store = PostgresStateStore("postgresql://u:p@localhost:5432/db", database=_FakeDb())
    with pytest.raises(TypeError):
        pg_store._run_tx("buggy", lambda _c: 1 + "x")  # type: ignore[operator]
    with pytest.raises(StateStorageError):
        pg_store._run_tx("transient", lambda _c: (_ for _ in ()).throw(RuntimeError("db down")))


def test_sync_extended_fields_reraises_non_column_psycopg_error_and_retries_relation_ddl() -> None:
    class _ColumnMissingErr(psycopg.Error):
        sqlstate = "42703"

    class _DiskFullErr(psycopg.Error):
        sqlstate = "53100"

    conn = _DummyConn()

    def _raise_col(_sql: str, _params: Any = ()) -> Any:
        if "UPDATE public.incidents" in _sql:
            raise _ColumnMissingErr("no extra_fields")
        return conn

    conn.execute = _raise_col  # type: ignore[method-assign]
    sync_extended_fields(conn, "INC-1", {"foo": "bar"})

    def _raise_disk(_sql: str, _params: Any = ()) -> Any:
        if "UPDATE public.incidents" in _sql:
            raise _DiskFullErr("disk full")
        return conn

    conn.execute = _raise_disk  # type: ignore[method-assign]
    with pytest.raises(psycopg.Error):
        sync_extended_fields(conn, "INC-2", {"foo": "bar"})

    class _TableMissingErr(psycopg.errors.UndefinedTable):
        sqlstate = "42P01"

    writes: list[str] = []
    created_tables: list[str] = []

    class _DdlConn(_DummyConn):
        def execute(self, sql: str, params: Any = ()) -> Any:
            self.sqls.append(sql)
            if "INSERT INTO public.user_blocks" in sql and not created_tables:
                raise _TableMissingErr("missing user_blocks")
            if "CREATE TABLE IF NOT EXISTS public.user_blocks" in sql:
                created_tables.append(sql)
            if "INSERT INTO public.user_blocks" in sql:
                writes.append(sql)
            return self

    ddl_conn = _DdlConn()
    pg_rel = PostgresStateStore("postgresql://u:p@localhost:5432/db", database=type("Db", (), {"connection": lambda _s: ddl_conn})())
    pg_rel.upsert_user_block("u1", "u2")
    assert len(created_tables) == 1
    assert len(writes) == 1
