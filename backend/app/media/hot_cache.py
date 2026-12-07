"""Low-latency L1 RAM + L2 Redis hot cache & HTTP 206 byte-range media streaming."""

from __future__ import annotations

import base64
from collections import OrderedDict
from collections.abc import Iterator
import json
import logging
from pathlib import Path
import threading

from fastapi import HTTPException
from fastapi.responses import StreamingResponse

from ..cache.redis_client import redis_client, safe_redis_call

_LOGGER = logging.getLogger("commencys.media.hot_cache")
_CHUNK_SIZE = 64 * 1024

_MAX_L1_ENTRIES = 64
_MAX_L1_TOTAL_BYTES = 24 * 1024 * 1024
_MAX_CACHEABLE_BYTES = 2_500_000
_REDIS_KEY_PREFIX = "media:hot:v1:"
_REDIS_TTL_S = 3600

_L1_LOCK = threading.Lock()
_L1_CACHE: OrderedDict[str, tuple[bytes, str]] = OrderedDict()
_L1_TOTAL_BYTES = 0


def _redis_key(media_id: str) -> str:
    return f"{_REDIS_KEY_PREFIX}{media_id.strip().lower()}"


def _store_l1(clean_id: str, raw: bytes, mime: str) -> None:
    global _L1_TOTAL_BYTES
    with _L1_LOCK:
        old = _L1_CACHE.pop(clean_id, None)
        if old is not None:
            _L1_TOTAL_BYTES -= len(old[0])
        _L1_CACHE[clean_id] = (raw, mime)
        _L1_TOTAL_BYTES += len(raw)
        while len(_L1_CACHE) > _MAX_L1_ENTRIES or _L1_TOTAL_BYTES > _MAX_L1_TOTAL_BYTES:
            _, evicted = _L1_CACHE.popitem(last=False)
            _L1_TOTAL_BYTES -= len(evicted[0])


def cache_media_blob(media_id: str, raw: bytes, mime: str) -> None:
    """Cache raw media bytes in process L1 LRU and local/remote Redis L2."""
    clean_id = media_id.strip().lower()
    if not clean_id or not raw or len(raw) > _MAX_CACHEABLE_BYTES:
        return
    _store_l1(clean_id, raw, mime)
    payload = json.dumps(
        {"m": mime, "b": base64.b64encode(raw).decode("ascii")},
        separators=(",", ":"),
    )
    safe_redis_call(
        lambda: redis_client.setex(_redis_key(clean_id), _REDIS_TTL_S, payload),
        lambda: None,
    )


def get_cached_media_blob(media_id: str) -> tuple[bytes, str] | None:
    """Return ``(raw_bytes, mime_type)`` from L1 RAM or Redis L2 if present."""
    clean_id = media_id.strip().lower()
    if not clean_id:
        return None
    with _L1_LOCK:
        hit = _L1_CACHE.get(clean_id)
        if hit is not None:
            _L1_CACHE.move_to_end(clean_id)
            return hit

    encoded = safe_redis_call(
        lambda: redis_client.get(_redis_key(clean_id)),
        lambda: None,
    )
    if not isinstance(encoded, str) or not encoded:
        return None
    try:
        parsed = json.loads(encoded)
        mime = str(parsed["m"]).strip()
        raw = base64.b64decode(str(parsed["b"]).encode("ascii"), validate=True)
    except (ValueError, KeyError, TypeError) as exc:
        _LOGGER.debug("Skipping corrupted Redis hot-cache entry for %s: %s", clean_id, type(exc).__name__)
        return None
    if not mime or not raw or len(raw) > _MAX_CACHEABLE_BYTES:
        return None
    _store_l1(clean_id, raw, mime)
    return raw, mime


def evict_media_blob(media_id: str) -> None:
    """Remove a media entry from both L1 LRU and Redis L2."""
    global _L1_TOTAL_BYTES
    clean_id = media_id.strip().lower()
    if not clean_id:
        return
    with _L1_LOCK:
        old = _L1_CACHE.pop(clean_id, None)
        if old is not None:
            _L1_TOTAL_BYTES -= len(old[0])
    safe_redis_call(lambda: redis_client.delete(_redis_key(clean_id)), lambda: 0)


def clear_l1_media_cache_for_tests() -> None:
    """Reset in-process L1 LRU state in isolated unit tests."""
    global _L1_TOTAL_BYTES
    with _L1_LOCK:
        _L1_CACHE.clear()
        _L1_TOTAL_BYTES = 0


def resolve_media_payload(media_id: str) -> tuple[bytes | None, object | None, str]:
    """Resolve media via L1 RAM -> Redis L2 -> disk/DB/R2 fallback, warming cache on miss."""
    from fastapi import HTTPException
    from .storage import resolve_media_file
    from .validation import MEDIA_ID_PATTERN

    clean_id = media_id.strip().lower()
    if not MEDIA_ID_PATTERN.match(clean_id):
        raise HTTPException(status_code=404, detail="Media not found.")
    if (cached := get_cached_media_blob(clean_id)) is not None:
        return cached[0], None, cached[1]
    file_path, mime = resolve_media_file(clean_id)
    if file_path.stat().st_size <= _MAX_CACHEABLE_BYTES:
        raw = file_path.read_bytes()
        cache_media_blob(clean_id, raw, mime)
        return raw, file_path, mime
    return None, file_path, mime


def parse_byte_range(range_header: str, file_size: int) -> tuple[int, int]:
    """Parse an HTTP ``Range: bytes=...`` header or raise HTTP 416."""
    header = range_header.strip()
    if file_size <= 0 or not header.lower().startswith("bytes="):
        raise HTTPException(
            status_code=416,
            headers={"Content-Range": f"bytes */{file_size}"},
            detail="Requested range not satisfiable.",
        )
    spec = header[6:].strip()
    if "," in spec or "-" not in spec:
        raise HTTPException(
            status_code=416,
            headers={"Content-Range": f"bytes */{file_size}"},
            detail="Requested range not satisfiable.",
        )
    start_str, end_str = spec.split("-", 1)
    start_str, end_str = start_str.strip(), end_str.strip()
    try:
        if not start_str and end_str:
            suffix = int(end_str)
            if suffix <= 0:
                raise ValueError("empty suffix")
            start = max(0, file_size - suffix)
            end = file_size - 1
        elif start_str and not end_str:
            start = int(start_str)
            end = file_size - 1
        elif start_str and end_str:
            start = int(start_str)
            end = min(int(end_str), file_size - 1)
        else:
            raise ValueError("empty range")
    except ValueError as exc:
        raise HTTPException(
            status_code=416,
            headers={"Content-Range": f"bytes */{file_size}"},
            detail="Requested range not satisfiable.",
        ) from exc
    if start < 0 or start >= file_size or end < start:
        raise HTTPException(
            status_code=416,
            headers={"Content-Range": f"bytes */{file_size}"},
            detail="Requested range not satisfiable.",
        )
    return start, end


def _iter_file_slice(file_path: Path, start: int, end: int) -> Iterator[bytes]:
    remaining = end - start + 1
    with file_path.open("rb") as handle:
        handle.seek(start)
        while remaining > 0:
            chunk = handle.read(min(_CHUNK_SIZE, remaining))
            if not chunk:
                break
            remaining -= len(chunk)
            yield chunk


def _iter_bytes_slice(raw_bytes: bytes, start: int, end: int) -> Iterator[bytes]:
    view = memoryview(raw_bytes)
    pos = start
    while pos <= end:
        chunk_end = min(pos + _CHUNK_SIZE, end + 1)
        yield bytes(view[pos:chunk_end])
        pos = chunk_end


def _build_range_response_meta(
    total_size: int,
    mime_type: str,
    range_header: str | None,
    *,
    etag: str | None = None,
) -> tuple[int, dict[str, str], tuple[int, int]]:
    headers = {
        "Accept-Ranges": "bytes",
        "X-Content-Type-Options": "nosniff",
        "Cache-Control": "private, max-age=86400, immutable",
    }
    if etag:
        headers["ETag"] = etag
    if range_header:
        start, end = parse_byte_range(range_header, total_size)
        headers["Content-Range"] = f"bytes {start}-{end}/{total_size}"
        headers["Content-Length"] = str(end - start + 1)
        return 206, headers, (start, end)
    headers["Content-Length"] = str(total_size)
    return 200, headers, (0, max(total_size - 1, -1))


def stream_file_range(
    file_path: Path,
    mime_type: str,
    range_header: str | None,
    *,
    etag: str | None = None,
) -> StreamingResponse:
    """Return HTTP 206 Partial Content when ``Range`` is present, else 200 OK."""
    file_size = file_path.stat().st_size
    status, headers, (start, end) = _build_range_response_meta(file_size, mime_type, range_header, etag=etag)
    body = _iter_file_slice(file_path, start, end) if file_size > 0 else iter(())
    return StreamingResponse(body, status_code=status, media_type=mime_type, headers=headers)


def stream_bytes_range(
    raw_bytes: bytes,
    mime_type: str,
    range_header: str | None,
    *,
    etag: str | None = None,
) -> StreamingResponse:
    """Stream in-memory/Redis-cached media bytes with full HTTP 206 Range & ETag support."""
    total_size = len(raw_bytes)
    status, headers, (start, end) = _build_range_response_meta(total_size, mime_type, range_header, etag=etag)
    body = _iter_bytes_slice(raw_bytes, start, end) if total_size > 0 else iter(())
    return StreamingResponse(body, status_code=status, media_type=mime_type, headers=headers)
