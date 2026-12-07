"""Pooled HTTPX transport, retry, and 3-tier Redis semantic cache helpers for Laya SystemOne."""

from __future__ import annotations

import asyncio
import json
import logging
import urllib.error
import urllib.request
from typing import Any
from collections.abc import Mapping
from weakref import WeakKeyDictionary

import httpx

from backend.app.cache import redis_client, safe_redis_call
from backend.app.triage.laya_normalizer import normalize_laya_response
from backend.app.triage.laya_systemone_schema import (
    SEMANTIC_CACHE_TTL_S,
    SYSTEMONE_DEFAULT_PATH,
    build_systemone_payload,
)

_LOGGER = logging.getLogger("commencys.laya_transport")
_LOOP_HTTP_CLIENTS: WeakKeyDictionary[asyncio.AbstractEventLoop, dict[float, httpx.AsyncClient]] = WeakKeyDictionary()


def pooled_client(timeout_s: float) -> httpx.AsyncClient:
    loop = asyncio.get_running_loop()
    bucket = _LOOP_HTTP_CLIENTS.setdefault(loop, {})
    key = round(float(timeout_s), 2)
    client = bucket.get(key)
    if client is None or client.is_closed:
        limits = httpx.Limits(max_keepalive_connections=8, max_connections=16)
        client = httpx.AsyncClient(timeout=key, limits=limits, follow_redirects=False)
        bucket[key] = client
    return client


async def close_pooled_clients() -> None:
    """Gracefully close pooled httpx.AsyncClient instances bound to the active loop."""
    loop = asyncio.get_running_loop()
    bucket = _LOOP_HTTP_CLIENTS.pop(loop, None)
    if not bucket:
        return
    for client in list(bucket.values()):
        if not client.is_closed:
            await client.aclose()


async def post_with_cold_retry(
    client: httpx.AsyncClient, endpoint: str, payload: dict[str, Any], headers: dict[str, str]
) -> httpx.Response:
    resp = await client.post(endpoint, json=payload, headers=headers)
    if resp.status_code in (502, 503):
        await asyncio.sleep(0.15)
        resp = await client.post(endpoint, json=payload, headers=headers)
    return resp


def cache_allowed(ticket: Mapping[str, Any]) -> bool:
    raw_stages = ticket.get("stage_timestamps")
    stages: Mapping[str, Any] = raw_stages if isinstance(raw_stages, Mapping) else {}
    return "triaged" not in stages and str(ticket.get("triage_status") or "pending") != "fallback"


def read_semantic_cache(cache_key: str, ticket: Mapping[str, Any], *, is_sos: bool) -> dict[str, Any] | None:
    cached = safe_redis_call(lambda: redis_client.get(cache_key), lambda: None)
    if not isinstance(cached, str) or not cached:
        return None
    try:
        raw_cached = json.loads(cached)
        if isinstance(raw_cached, Mapping):
            return normalize_laya_response(raw_cached, ticket, is_sos=is_sos)
    except (ValueError, TypeError):
        return None
    return None


def write_semantic_cache(cache_key: str, raw_item: Mapping[str, Any]) -> None:
    encoded = json.dumps(dict(raw_item))
    safe_redis_call(lambda: redis_client.set(cache_key, encoded, ex=SEMANTIC_CACHE_TTL_S), lambda: "OK")


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req: Any, fp: Any, code: int, msg: str, headers: Any, newurl: str) -> None:  # noqa: D401
        raise urllib.error.HTTPError(req.full_url, code, f"Redirect blocked ({code})", headers, fp)


def http_probe_health(health_url: str) -> tuple[bool, int | None, str, list[str]]:
    """Menjalankan probe HTTP GET 2xx non-redirect ke endpoint kesehatan Laya."""
    if not health_url.startswith(("http://", "https://")):
        return False, None, "Skema URL kesehatan Laya tidak valid", []
    try:
        req = urllib.request.Request(health_url, method="GET")  # noqa: S310
        with urllib.request.build_opener(_NoRedirectHandler()).open(req, timeout=2.0) as resp:
            code = int(getattr(resp, "status", 200))
            body = json.loads(resp.read(4096).decode("utf-8", errors="ignore") or "{}")
            has_loaded_key = isinstance(body, dict) and "loaded" in body
            loaded = list(body.get("loaded") or []) if isinstance(body, dict) else []
            note = f"Laya merespons HTTP {code}" + (
                " (cold: model belum dimuat)" if has_loaded_key and not loaded else ""
            )
            return 200 <= code < 300, code, note, loaded
    except urllib.error.HTTPError as exc:
        return False, exc.code, f"Laya HTTP {exc.code}", []
    except (urllib.error.URLError, OSError, TimeoutError, ValueError, UnicodeError, RuntimeError) as exc:
        _LOGGER.warning("Laya health probe unreachable (%s): %s", health_url, type(exc).__name__)
        return False, None, f"Laya tidak terjangkau di {health_url}: {type(exc).__name__}", []


def http_warmup_laya(base_url: str, *, checkpoint: str = "") -> bool:
    """Memicu pemuatan checkpoint Laya secara sinkron saat /health mengembalikan loaded=[]."""
    target_url = base_url.rstrip("/") + SYSTEMONE_DEFAULT_PATH
    if not target_url.startswith(("http://", "https://")):
        return False
    try:
        body = json.dumps(
            build_systemone_payload(
                {"title": "Warmup", "description": "Probe", "category": "other"}, checkpoint=checkpoint
            )
        ).encode("utf-8")
        req = urllib.request.Request(target_url, data=body, headers={"Content-Type": "application/json"}, method="POST")  # noqa: S310
        with urllib.request.build_opener(_NoRedirectHandler()).open(req, timeout=35.0) as resp:
            return 200 <= int(getattr(resp, "status", 200)) < 300
    except (urllib.error.URLError, OSError, TimeoutError, ValueError, RuntimeError) as exc:
        _LOGGER.warning("Laya warmup failed for %s: %s", base_url, type(exc).__name__)
        return False
