"""PostgreSQL URL normalization, pool sizing, connection lifecycle, and readiness diagnostics."""

from __future__ import annotations

from contextlib import contextmanager
from dataclasses import dataclass, field
import logging
import os
from typing import Any
from collections.abc import Iterator, Mapping
import urllib.parse

from psycopg import errors as psycopg_errors
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool, PoolTimeout

from backend.app.config import Settings

_logger = logging.getLogger(__name__)
logging.getLogger("psycopg.pool").setLevel(logging.ERROR)

_POOL_ACQUIRE_TIMEOUT_S = 15.0
_STRIPPED_PARAMS = frozenset({"channel_binding", "connection_limit", "pool_timeout"})
_DEFAULT_DB_POOL_MAX = 6
_DEFAULT_STATEMENT_TIMEOUT_MS = 8000
_DEFAULT_LOCK_TIMEOUT_MS = 3000
_LOCAL_PG_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})

_DIAGNOSTIC_SQL = """
SELECT current_user                                        AS role,
       current_setting('server_version')                   AS server_version,
       (SELECT extversion FROM pg_extension WHERE extname = 'postgis') AS postgis_version,
       (SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid())      AS tls
"""


def _read_timeout_ms(env: Mapping[str, str], key: str, default_ms: int) -> int:
    raw = str(env.get(key) or "").strip()
    if raw == "0":
        return 0
    return int(raw) if raw.isdigit() and int(raw) > 0 else default_ms


def resolve_pg_pool_kwargs(env: Mapping[str, str] | None = None) -> dict[str, Any]:
    """Return shared psycopg3 connection kwargs with bounded SQL statement and lock timeouts."""
    runtime_env = env if env is not None else os.environ
    stmt_ms = _read_timeout_ms(runtime_env, "PG_STATEMENT_TIMEOUT_MS", _DEFAULT_STATEMENT_TIMEOUT_MS)
    lock_ms = _read_timeout_ms(runtime_env, "PG_LOCK_TIMEOUT_MS", _DEFAULT_LOCK_TIMEOUT_MS)
    kwargs: dict[str, Any] = {"row_factory": dict_row, "autocommit": True}
    opts: list[str] = []
    if stmt_ms > 0:
        opts.append(f"-c statement_timeout={stmt_ms}")
    if lock_ms > 0:
        opts.append(f"-c lock_timeout={lock_ms}")
    if opts:
        kwargs["options"] = " ".join(opts)
    return kwargs


def resolve_db_pool_min_size(env: Mapping[str, str] | None = None, conninfo: str = "") -> int:
    """Keep 1 warm connection on loopback Postgres; 0 on cloud/serverless scale-to-zero hosts."""
    runtime_env = env if env is not None else os.environ
    raw_min = str(runtime_env.get("DB_POOL_MIN") or "").strip()
    if raw_min.isdigit():
        return max(0, min(4, int(raw_min)))
    try:
        host = (urllib.parse.urlsplit(conninfo).hostname or "").strip().lower()
    except ValueError:
        host = ""
    return 1 if host in _LOCAL_PG_HOSTS else 0


def resolve_db_pool_limits(env: Mapping[str, str] | None = None) -> tuple[int, float]:
    """Resolve psycopg ConnectionPool max_size and timeout from environment."""
    runtime_env = env if env is not None else os.environ
    raw_max = str(runtime_env.get("DB_POOL_MAX") or "").strip()
    max_size = int(raw_max) if raw_max.isdigit() and int(raw_max) > 0 else _DEFAULT_DB_POOL_MAX
    raw_timeout = str(runtime_env.get("DB_POOL_TIMEOUT_S") or "").strip()
    try:
        timeout_val = float(raw_timeout)
        pool_timeout = timeout_val if timeout_val > 0 else 10.0
    except ValueError:
        pool_timeout = 10.0
    return max_size, pool_timeout


def build_effective_database_url(raw_url: str | None, env: Mapping[str, str] | None = None) -> str:
    """Normalize PostgreSQL URLs for psycopg3 by stripping channel_binding and Prisma query params."""
    _ = env
    if not raw_url:
        return ""
    trimmed = raw_url.strip()
    if not trimmed.lower().startswith(("postgres://", "postgresql://")):
        return trimmed
    parsed = urllib.parse.urlsplit(trimmed)
    if not parsed.scheme or not parsed.netloc:
        raise ValueError("Invalid PostgreSQL database URI: missing host or scheme.")
    params = urllib.parse.parse_qsl(parsed.query, keep_blank_values=True)
    filtered = [(k, v) for k, v in params if k.lower() not in _STRIPPED_PARAMS]
    new_query = urllib.parse.urlencode(filtered)
    return urllib.parse.urlunsplit((parsed.scheme, parsed.netloc, parsed.path, new_query, parsed.fragment))


@dataclass(frozen=True)
class DatabaseStatus:
    reachable: bool
    detail: str
    server_version: str | None = None
    postgis_version: str | None = None
    role: str | None = None
    tls: bool | None = None
    configured: bool = True
    extra: dict[str, Any] = field(default_factory=dict)


class DatabaseNotConfiguredError(RuntimeError):
    """Raised when application database credentials are unset."""


class Database:
    """Single shared psycopg ConnectionPool per API process."""

    def __init__(self, settings: Settings) -> None:
        self._settings = settings
        self._pool: ConnectionPool | None = None
        self._last_error: str | None = None

    @property
    def is_configured(self) -> bool:
        return self._settings.is_database_configured

    def open(self) -> None:
        if self._pool is not None or not self.is_configured:
            return
        conninfo = build_effective_database_url(self._settings.app_database_url(), os.environ)
        pool_max, pool_timeout = resolve_db_pool_limits(os.environ)
        pool_min = resolve_db_pool_min_size(os.environ, conninfo)
        self._pool = ConnectionPool(
            conninfo=conninfo,
            min_size=pool_min,
            max_size=pool_max,
            timeout=pool_timeout,
            open=False,
            kwargs=resolve_pg_pool_kwargs(os.environ),
        )
        self._pool.open(wait=False)

    def pool_metrics(self) -> dict[str, int]:
        if self._pool is None:
            return {"pool_size": 0, "pool_available": 0, "pool_in_use": 0, "requests_waiting": 0}
        stats = self._pool.get_stats()
        size = int(stats.get("pool_size", 0))
        avail = int(stats.get("pool_available", 0))
        return {
            "pool_size": size,
            "pool_available": avail,
            "pool_in_use": max(0, size - avail),
            "requests_waiting": int(stats.get("requests_waiting", 0)),
        }

    def close(self) -> None:
        if self._pool is None:
            return
        self._pool.close()
        self._pool = None

    @contextmanager
    def connection(self) -> Iterator[Any]:
        if not self.is_configured:
            raise DatabaseNotConfiguredError(
                "Database credentials are not configured (DATABASE_URL / POSTGRES_APP_PASSWORD is empty)."
            )
        if self._pool is None:
            self.open()
        assert self._pool is not None
        try:
            with self._pool.connection(timeout=_POOL_ACQUIRE_TIMEOUT_S) as conn:
                yield conn
        except PoolTimeout as exc:
            raise TimeoutError("Timed out waiting for a database connection.") from exc

    def status(self) -> DatabaseStatus:
        if not self.is_configured:
            return DatabaseStatus(
                reachable=False,
                configured=False,
                detail="Database target is not configured. Set DATABASE_URL or POSTGRES_APP_PASSWORD in .env to enable the readiness probe.",
            )
        try:
            with self.connection() as conn, conn.cursor() as cur:
                cur.execute(_DIAGNOSTIC_SQL)
                row = cur.fetchone() or {}
        except (psycopg_errors.Error, TimeoutError, OSError) as exc:
            self._last_error = f"{type(exc).__name__}: {exc}"
            _logger.warning("Database readiness probe failed: %s", self._last_error)
            return DatabaseStatus(
                reachable=False,
                detail="Database is not reachable from the API process.",
                extra={"error": self._last_error, "pool": self.pool_metrics()},
            )
        self._last_error = None
        return DatabaseStatus(
            reachable=True,
            detail="Database connection succeeded.",
            server_version=row.get("server_version"),
            postgis_version=row.get("postgis_version"),
            role=row.get("role"),
            tls=row.get("tls"),
            extra={"pool": self.pool_metrics()},
        )


__all__ = [
    "Database",
    "DatabaseNotConfiguredError",
    "DatabaseStatus",
    "build_effective_database_url",
    "resolve_db_pool_limits",
    "resolve_db_pool_min_size",
    "resolve_pg_pool_kwargs",
]
