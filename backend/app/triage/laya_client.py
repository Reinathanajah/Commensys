"""Asynchronous pooled Laya SystemOne HTTP client (single, batch, warmup, 3-tier semantic cache)."""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, field
import logging
from typing import Any
from collections.abc import Awaitable, Callable, Mapping, Sequence
from weakref import WeakKeyDictionary

import httpx

from backend.app import admin_control
from backend.app.config import Settings, get_settings
from backend.app.security_guards import security_telemetry, validate_service_url
from backend.app.triage.laya_normalizer import build_local_advice, normalize_laya_response
from backend.app.triage.laya_systemone_schema import (
    SYSTEMONE_BATCH_PATH,
    SYSTEMONE_DEFAULT_PATH,
    build_semantic_cache_key,
    build_systemone_batch_payload,
    build_systemone_payload,
    canonicalize_laya_base_url,
    canonicalize_laya_path,
)
from backend.app.triage.laya_transport import (
    cache_allowed,
    pooled_client,
    post_with_cold_retry,
    read_semantic_cache,
    write_semantic_cache,
)

_LOGGER = logging.getLogger("commencys.laya_client")
_LAYA_HTTP_ERRORS = (httpx.HTTPError, OSError, TimeoutError, RuntimeError, ValueError, TypeError)
_MAX_COALESCE_BATCH = 16
ClassifyResult = tuple[dict[str, Any] | None, str]
SingleClassifyFn = Callable[..., Awaitable[ClassifyResult]]
BatchClassifyFn = Callable[..., Awaitable[list[ClassifyResult]]]
__all__ = [
    "build_local_advice",
    "coalesced_laya_classify",
    "probe_and_warmup_laya",
    "try_laya_batch_classify",
    "try_laya_classify",
]


@dataclass
class _PendingClassify:
    ticket: Mapping[str, Any]
    is_sos: bool
    settings: Settings | None
    future: asyncio.Future[ClassifyResult]


@dataclass
class _LoopCoalescer:
    in_flight: bool = False
    queue: list[_PendingClassify] = field(default_factory=list)
    drain_task: asyncio.Task[None] | None = None


_LOOP_COALESCERS: WeakKeyDictionary[asyncio.AbstractEventLoop, _LoopCoalescer] = WeakKeyDictionary()


def _state_for_loop() -> _LoopCoalescer:
    return _LOOP_COALESCERS.setdefault(asyncio.get_running_loop(), _LoopCoalescer())


async def _drain_queue(
    state: _LoopCoalescer,
    *,
    single_fn: SingleClassifyFn,
    batch_fn: BatchClassifyFn,
) -> None:
    try:
        while state.queue:
            state.in_flight = True
            batch = state.queue[:_MAX_COALESCE_BATCH]
            del state.queue[:_MAX_COALESCE_BATCH]
            try:
                if len(batch) == 1:
                    item = batch[0]
                    res = await single_fn(item.ticket, is_sos=item.is_sos, settings=item.settings)
                    if not item.future.done():
                        item.future.set_result(res)
                else:
                    results = await batch_fn([b.ticket for b in batch], settings=batch[0].settings)
                    for idx, item in enumerate(batch):
                        res = results[idx] if idx < len(results) else (None, "laya_error:batch_mismatch")
                        if not item.future.done():
                            item.future.set_result(res)
            except Exception as exc:  # broad-except-boundary: resolves queued coalesced futures on worker error so callers never deadlock
                _LOGGER.warning("Laya coalesced classify failed (batch=%d): %s", len(batch), type(exc).__name__)
                err: ClassifyResult = (None, f"laya_error:{type(exc).__name__}")
                for item in batch:
                    if not item.future.done():
                        item.future.set_result(err)
            finally:
                state.in_flight = False
    finally:
        state.drain_task = None


async def coalesced_laya_classify(
    ticket: Mapping[str, Any],
    *,
    is_sos: bool,
    settings: Settings | None = None,
    single_fn: SingleClassifyFn,
    batch_fn: BatchClassifyFn,
) -> ClassifyResult:
    """Run immediately with 0ms delay when idle; coalesce concurrent burst calls into /batch."""
    state = _state_for_loop()
    if not state.in_flight and not state.queue:
        state.in_flight = True
        try:
            return await single_fn(ticket, is_sos=is_sos, settings=settings)
        finally:
            state.in_flight = False
            if state.queue and (state.drain_task is None or state.drain_task.done()):
                state.drain_task = asyncio.create_task(_drain_queue(state, single_fn=single_fn, batch_fn=batch_fn))

    fut: asyncio.Future[ClassifyResult] = asyncio.get_running_loop().create_future()
    state.queue.append(_PendingClassify(ticket=ticket, is_sos=is_sos, settings=settings, future=fut))
    if not state.in_flight and (state.drain_task is None or state.drain_task.done()):
        state.drain_task = asyncio.create_task(_drain_queue(state, single_fn=single_fn, batch_fn=batch_fn))
    return await fut


def _resolve_laya_target(settings: Settings | None = None) -> tuple[str | None, str, dict[str, str], float, str]:
    cfg = settings or get_settings()
    policy = admin_control.admin_control.get_flows().get("policy", {})
    if not bool(policy.get("laya_enabled", True)):
        return None, "laya_disabled", {}, 0.0, ""
    base_url = canonicalize_laya_base_url(str(policy.get("laya_base_url") or cfg.laya_base_url or ""))
    if not base_url:
        return None, "laya_unconfigured", {}, 0.0, ""
    ok, reason = validate_service_url(
        base_url, allow_private_hosts=True, allowlisted_hosts=("127.0.0.1", "localhost", "::1")
    )
    if not ok:
        security_telemetry.inc("ssrf_rejected")
        return None, f"ssrf_blocked:{reason}", {}, 0.0, ""
    timeout_s = float(policy.get("laya_timeout_s") or cfg.laya_timeout_s or 12.0)
    headers = {"Accept": "application/json"}
    api_key = cfg.laya_api_key.get_secret_value() if cfg.laya_api_key else ""
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
        headers["X-API-Key"] = api_key
    checkpoint = str(policy.get("laya_checkpoint") or cfg.laya_checkpoint or "").strip()
    return base_url, "ok", headers, timeout_s, checkpoint


async def try_laya_classify(
    ticket: Mapping[str, Any], *, is_sos: bool, settings: Settings | None = None
) -> tuple[dict[str, Any] | None, str]:
    cfg = settings or get_settings()
    base_url, status_or_err, headers, timeout_s, checkpoint = await asyncio.to_thread(_resolve_laya_target, cfg)
    if base_url is None:
        return None, status_or_err
    endpoint = base_url + canonicalize_laya_path(cfg.laya_classify_path, default_path=SYSTEMONE_DEFAULT_PATH)
    payload = build_systemone_payload(ticket, is_sos=is_sos, checkpoint=checkpoint)
    cache_key = build_semantic_cache_key(endpoint, payload["state"], checkpoint=checkpoint)
    allow_cache = cache_allowed(ticket)
    if allow_cache:
        hit = read_semantic_cache(cache_key, ticket, is_sos=is_sos)
        if hit is not None:
            return hit, "laya_private"
    try:
        response = await post_with_cold_retry(pooled_client(timeout_s), endpoint, payload, headers)
        if response.status_code >= 400:
            return None, f"laya_error:http_{response.status_code}"
        raw = response.json()
        if not isinstance(raw, Mapping):
            return None, "laya_error:invalid_json_shape"
        if allow_cache:
            write_semantic_cache(cache_key, raw)
        return normalize_laya_response(raw, ticket, is_sos=is_sos), "laya_private"
    except _LAYA_HTTP_ERRORS as exc:
        _LOGGER.warning("Laya single classify fallback: %s", type(exc).__name__)
        return None, f"laya_error:{type(exc).__name__}"


def _is_sos_ticket(ticket: Mapping[str, Any]) -> bool:
    return "sos" in (str(ticket.get("category") or "").lower(), str(ticket.get("urgency_source") or "").lower())


async def try_laya_batch_classify(
    tickets: Sequence[Mapping[str, Any]], *, settings: Settings | None = None
) -> list[tuple[dict[str, Any] | None, str]]:
    if not tickets:
        return []
    cfg = settings or get_settings()
    base_url, status_or_err, headers, timeout_s, checkpoint = await asyncio.to_thread(_resolve_laya_target, cfg)
    if base_url is None:
        return [(None, status_or_err) for _ in tickets]
    single_ep = base_url + canonicalize_laya_path(cfg.laya_classify_path, default_path=SYSTEMONE_DEFAULT_PATH)
    batch_ep = base_url + canonicalize_laya_path(cfg.laya_batch_path, default_path=SYSTEMONE_BATCH_PATH)
    full_payload = build_systemone_batch_payload(tickets, checkpoint=checkpoint)
    out: list[tuple[dict[str, Any] | None, str] | None] = [None] * len(tickets)
    misses: list[tuple[int, Mapping[str, Any], str]] = []
    for idx, (t, state_txt) in enumerate(zip(tickets, full_payload["states"])):
        ck = build_semantic_cache_key(single_ep, state_txt, checkpoint=checkpoint)
        hit = read_semantic_cache(ck, t, is_sos=_is_sos_ticket(t)) if cache_allowed(t) else None
        if hit is not None:
            out[idx] = (hit, "laya_private")
        else:
            misses.append((idx, t, ck))
    if not misses:
        return [r for r in out if r is not None]
    try:
        sub: dict[str, Any] = {
            "questions": full_payload["questions"],
            "states": [full_payload["states"][i] for i, _, _ in misses],
        }
        if checkpoint:
            sub["checkpoint"] = checkpoint
        resp = await post_with_cold_retry(pooled_client(max(timeout_s, 15.0)), batch_ep, sub, headers)
        if resp.status_code >= 400:
            return [r if r is not None else (None, f"laya_error:http_{resp.status_code}") for r in out]
        raw = resp.json()
        items = raw.get("results") if isinstance(raw, Mapping) else (raw if isinstance(raw, list) else None)
        if not isinstance(items, list) or len(items) != len(misses):
            return [r if r is not None else (None, "laya_error:invalid_batch_shape") for r in out]
        for (idx, t, ck), item in zip(misses, items):
            if isinstance(item, Mapping):
                if cache_allowed(t):
                    write_semantic_cache(ck, item)
                out[idx] = (normalize_laya_response(item, t, is_sos=_is_sos_ticket(t)), "laya_private")
            else:
                out[idx] = (None, "laya_error:invalid_json_shape")
        return [r for r in out if r is not None]
    except _LAYA_HTTP_ERRORS as exc:
        _LOGGER.warning("Laya batch classify fallback (count=%d): %s", len(misses), type(exc).__name__)
        err = f"laya_error:{type(exc).__name__}"
        return [r if r is not None else (None, err) for r in out]


async def probe_and_warmup_laya(*, settings: Settings | None = None) -> dict[str, Any]:
    cfg = settings or get_settings()
    base_url, status_or_err, headers, _, checkpoint = await asyncio.to_thread(_resolve_laya_target, cfg)
    if base_url is None:
        return {"ok": False, "reason": status_or_err}
    try:
        client = pooled_client(float(cfg.laya_warmup_timeout_s))
        h = await client.get(base_url + "/health", headers=headers)
        data = h.json() if 200 <= h.status_code < 300 else {}
        loaded = list(data.get("loaded") or []) if isinstance(data, Mapping) else []
        cp_tag = checkpoint.split("/")[-1].replace("laya-", "").lower() if checkpoint else ""
        conflict = bool(loaded and cp_tag and not any(cp_tag in str(m).lower() for m in loaded))
        warmed = False
        if (
            200 <= h.status_code < 300
            and isinstance(data, Mapping)
            and ("loaded" not in data or not loaded)
            and not conflict
        ):
            ep = base_url + canonicalize_laya_path(cfg.laya_classify_path, default_path=SYSTEMONE_DEFAULT_PATH)
            await client.post(
                ep,
                json=build_systemone_payload(
                    {"title": "Warmup", "description": "Probe startup", "category": "other"}, checkpoint=checkpoint
                ),
                headers=headers,
            )
            warmed = True
        return {
            "ok": 200 <= h.status_code < 300,
            "status_code": h.status_code,
            "loaded": loaded,
            "warmed": warmed,
            "checkpoint_conflict": conflict,
        }
    except _LAYA_HTTP_ERRORS as exc:
        _LOGGER.warning("Laya probe/warmup skipped: %s", type(exc).__name__)
        return {"ok": False, "reason": f"laya_error:{type(exc).__name__}"}
