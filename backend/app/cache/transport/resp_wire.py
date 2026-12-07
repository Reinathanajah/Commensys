"""RESP wire encoding/decoding, pooled TCP/TLS execution, command builder, & resilient pipeline."""

from __future__ import annotations

from collections import deque
from functools import lru_cache
import logging
import socket
import ssl
import threading
from typing import Any
import urllib.parse

_LOGGER = logging.getLogger("commencys.redis.wire")
_MAX_IDLE_PER_URL = 16
_POOL_LOCK = threading.Lock()
_POOLS: dict[str, deque[tuple[Any, Any]]] = {}

WRITE_MIRROR_METHODS = frozenset(
    {
        "set",
        "setex",
        "incr",
        "delete",
        "expire",
        "sadd",
        "srem",
        "zadd",
        "zrem",
        "zremrangebyscore",
        "geoadd",
        "lpush",
        "rpush",
        "ltrim",
        "hset",
        "hdel",
        "hincrby",
    }
)


class RedisTransportError(RuntimeError):
    """Raised on Redis network, timeout, auth, or quota exhaustion errors."""

    def __init__(self, message: str, *, is_quota_error: bool = False) -> None:
        super().__init__(message)
        self.is_quota_error = is_quota_error


def is_quota_error_message(msg: str) -> bool:
    low = (msg or "").lower()
    return (
        "max daily request limit exceeded" in low
        or "max requests limit" in low
        or "err max requests" in low
        or "quota exceeded" in low
    )


@lru_cache(maxsize=1)
def get_ssl_context() -> ssl.SSLContext:
    return ssl.create_default_context()


def _close_quietly(sock: Any, rfile: Any) -> None:
    for handle in (rfile, sock):
        if handle is None:
            continue
        try:
            handle.close()
        except (OSError, ValueError, BufferError) as exc:
            _LOGGER.debug("RESP socket close ignored: %s", type(exc).__name__)


def borrow_pooled_conn(redis_url: str, timeout_s: float) -> tuple[Any, Any] | None:
    with _POOL_LOCK:
        bucket = _POOLS.get(redis_url)
        if not bucket:
            return None
        sock, rfile = bucket.popleft()
    try:
        sock.settimeout(timeout_s)
        return sock, rfile
    except (OSError, ValueError) as exc:
        _LOGGER.debug("Discarding stale pooled RESP connection: %s", type(exc).__name__)
        _close_quietly(sock, rfile)
        return None


def open_resp_conn(redis_url: str, timeout_s: float) -> tuple[Any, Any, str, str]:
    parsed = urllib.parse.urlparse(redis_url)
    host, port = parsed.hostname or "127.0.0.1", int(parsed.port or 6379)
    use_tls = parsed.scheme.lower() == "rediss"
    user = urllib.parse.unquote(parsed.username or "default")
    password = urllib.parse.unquote(parsed.password or "")
    raw_sock = socket.create_connection((host, port), timeout=timeout_s)
    try:
        raw_sock.settimeout(timeout_s)
        sock: Any = get_ssl_context().wrap_socket(raw_sock, server_hostname=host) if use_tls else raw_sock
        rfile = sock.makefile("rwb")
        return sock, rfile, user, password
    except (OSError, ValueError):
        _close_quietly(raw_sock, None)
        raise


def release_pooled_conn(redis_url: str, sock: Any, rfile: Any) -> None:
    with _POOL_LOCK:
        bucket = _POOLS.setdefault(redis_url, deque())
        if len(bucket) < _MAX_IDLE_PER_URL:
            bucket.append((sock, rfile))
            return
    _close_quietly(sock, rfile)


def clear_resp_pools() -> None:
    with _POOL_LOCK:
        items = list(_POOLS.values())
        _POOLS.clear()
    for bucket in items:
        for sock, rfile in bucket:
            _close_quietly(sock, rfile)


def encode_resp_command(args: list[Any]) -> bytes:
    parts = [f"*{len(args)}\r\n".encode()]
    for arg in args:
        raw = bytes(arg) if isinstance(arg, (bytes, bytearray)) else str(arg).encode("utf-8")
        parts.append(f"${len(raw)}\r\n".encode() + raw + b"\r\n")
    return b"".join(parts)


def read_resp_value(rfile: Any) -> Any:
    line = rfile.readline()
    if not line:
        raise RedisTransportError("Connection closed by Redis server")
    prefix, body = line[:1], line[1:].rstrip(b"\r\n").decode("utf-8", errors="replace")
    if prefix == b"+":
        return body
    if prefix == b"-":
        raise RedisTransportError(body, is_quota_error=is_quota_error_message(body))
    if prefix == b":":
        return int(body)
    if prefix == b"$":
        length = int(body)
        if length < 0:
            return None
        data = rfile.read(length)
        rfile.read(2)
        return data.decode("utf-8", errors="replace")
    if prefix == b"*":
        count = int(body)
        return None if count < 0 else [read_resp_value(rfile) for _ in range(count)]
    raise RedisTransportError(f"Unexpected RESP prefix: {prefix!r}")


def _send_commands(sock: Any, rfile: Any, commands: list[list[Any]]) -> list[Any]:
    wire = bytearray()
    for cmd in commands:
        wire.extend(encode_resp_command(cmd))
    rfile.write(bytes(wire))
    rfile.flush()
    return [read_resp_value(rfile) for _ in commands]


def execute_resp_batch(redis_url: str, commands: list[list[Any]], *, timeout_s: float) -> list[Any]:
    pooled = borrow_pooled_conn(redis_url, timeout_s)
    if pooled is not None:
        sock, rfile = pooled
        try:
            res = _send_commands(sock, rfile, commands)
            release_pooled_conn(redis_url, sock, rfile)
            return res
        except (OSError, RedisTransportError) as exc:
            _close_quietly(sock, rfile)
            if isinstance(exc, RedisTransportError) and "Connection closed" not in str(exc):
                raise
    sock, rfile = None, None
    try:
        sock, rfile, user, password = open_resp_conn(redis_url, timeout_s)
        if password:
            _send_commands(sock, rfile, [["AUTH", user, password]])
        res = _send_commands(sock, rfile, commands)
        release_pooled_conn(redis_url, sock, rfile)
        return res
    except RedisTransportError:
        _close_quietly(sock, rfile)
        raise
    except (OSError, TimeoutError, ValueError, UnicodeError) as exc:
        _close_quietly(sock, rfile)
        raise RedisTransportError(f"{type(exc).__name__}: {exc}") from exc


def build_wire_cmd(method: str, args: tuple[Any, ...], kwargs: dict[str, Any]) -> list[Any]:
    cmd_name = "DEL" if method == "delete" else method.upper()
    if method == "zadd" and len(args) >= 2 and isinstance(args[1], dict):
        flat_args: list[Any] = [args[0]]
        for member, score in args[1].items():
            flat_args.extend([score, member])
    else:
        flat_args = []
        for a in args:
            if isinstance(a, (list, tuple, set)) and method in {"delete", "mget", "sadd", "srem", "zrem"}:
                flat_args.extend(a)
            elif method == "hset" and isinstance(a, dict):
                for k, v in a.items():
                    flat_args.extend([k, v])
            else:
                flat_args.append(a)
    if method == "set":
        if kwargs.get("ex") is not None:
            flat_args.extend(["EX", int(kwargs["ex"])])
        if kwargs.get("px") is not None:
            flat_args.extend(["PX", int(kwargs["px"])])
        if kwargs.get("nx"):
            flat_args.append("NX")
    elif method == "hset" and kwargs.get("mapping"):
        for k, v in kwargs["mapping"].items():
            flat_args.extend([k, v])
    elif method == "georadius" and "WITHDIST" not in {str(x).upper() for x in flat_args}:
        flat_args.extend(["WITHDIST", "ASC"])
    return [cmd_name, *flat_args]


def normalize_remote_result(method: str, value: Any) -> Any:
    if method == "hgetall" and isinstance(value, list):
        return {str(value[i]): str(value[i + 1]) for i in range(0, len(value) - 1, 2)}
    return value


class ResilientPipeline:
    def __init__(self, proxy: Any) -> None:
        self._proxy = proxy
        self.ops: list[tuple[str, tuple[Any, ...], dict[str, Any]]] = []

    def __getattr__(self, name: str) -> Any:
        target = "delete" if name == "del" else name

        def _enqueue(*a: Any, **kw: Any) -> ResilientPipeline:
            self.ops.append((target, a, kw))
            return self

        return _enqueue

    def execute(self) -> list[Any]:
        if not self.ops:
            return []
        if self._proxy.should_try_remote():
            try:
                wire_cmds = [build_wire_cmd(m, a, kw) for m, a, kw in self.ops]
                remote_results = self._proxy.transport.execute_batch(wire_cmds)
                self._proxy.record_remote_success()
                for m, a, kw in self.ops:
                    if m in WRITE_MIRROR_METHODS:
                        getattr(self._proxy.memory_store, m)(*a, **kw)
                return [normalize_remote_result(m, r) for (m, _, _), r in zip(self.ops, remote_results)]
            except (RedisTransportError, OSError, TimeoutError, RuntimeError, ValueError, TypeError) as exc:
                is_quota = isinstance(exc, RedisTransportError) and exc.is_quota_error
                self._proxy.mark_fallback("quota limit exceeded" if is_quota else "pipeline error", exc)
        return [getattr(self._proxy.memory_store, m)(*a, **kw) for m, a, kw in self.ops]
