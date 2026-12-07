"""Cross-worker Redis Pub/Sub bridge for WS broadcast fanout and typed state sync."""

from __future__ import annotations

import asyncio
from contextlib import suppress
import json
import logging
import ssl
from typing import Any
from collections.abc import Awaitable, Callable, Mapping
import urllib.parse
from uuid import uuid4

from fastapi.concurrency import run_in_threadpool

from ..cache.redis_client import redis_client
from ..cache.transport import RedisTransportError
from ..cache.transport.resp_wire import encode_resp_command
from ..config import Settings, get_settings

_LOGGER = logging.getLogger("commencys.realtime.redis_fanout")
WS_FANOUT_CHANNEL = "commencys:ws:alerts"
STATE_SYNC_CHANNEL = "commencys:state:sync"
WORKER_ID = uuid4().hex[:12]


def is_remote_pubsub_enabled(settings: Settings | None = None) -> bool:
    cfg = settings or get_settings()
    if not cfg.redis_pubsub_enabled or not cfg.redis_url.get_secret_value().strip():
        return False
    if getattr(redis_client, "_force_memory", False) or redis_client.using_fallback:
        return False
    return bool(redis_client.transport and redis_client.transport.is_configured)


def build_sync_payload(
    worker_id: str, ticket_id: str = "", *, kind: str = "ticket", extra: dict[str, Any] | None = None
) -> dict[str, Any] | None:
    payload: dict[str, Any] = {"origin": worker_id, "kind": kind}
    if ticket_id:
        payload["ticket_id"] = ticket_id
    if extra:
        payload.update(extra)
    return None if (kind == "ticket" and not payload.get("ticket_id")) else payload


def publish_state_sync_sync(
    channel: str, worker_id: str, ticket_id: str = "", *, kind: str = "ticket", extra: dict[str, Any] | None = None
) -> None:
    if (payload := build_sync_payload(worker_id, ticket_id, kind=kind, extra=extra)) is None:
        return
    try:
        redis_client.publish(channel, json.dumps(payload, separators=(",", ":")))
    except (RedisTransportError, OSError, TimeoutError, RuntimeError, ValueError, TypeError) as exc:
        _LOGGER.debug("Redis sync state publish skipped: %s", type(exc).__name__)


async def dispatch_state_sync_event(
    payload: Mapping[str, Any],
    *,
    refresh_ticket_fn: Callable[[str], Awaitable[None]] | None = None,
) -> None:
    """Apply typed cache invalidation or selective point reload received via `commencys:state:sync`."""
    kind = str(payload.get("kind") or "ticket").strip().lower()
    if kind == "ticket":
        ticket_id = str(payload.get("ticket_id") or "").strip()
        if not ticket_id:
            return
        from ..routing.responder_telemetry import invalidate_responder_telemetry

        invalidate_responder_telemetry(ticket_id)
        if refresh_ticket_fn is not None:
            await refresh_ticket_fn(ticket_id)
        return

    if kind == "auth_user":
        from .. import auth_service

        user_id = str(payload.get("user_id") or "").strip()
        deleted = bool(payload.get("deleted", False))
        if user_id:
            await run_in_threadpool(auth_service.auth_service.sync_user_from_store, user_id, deleted=deleted)
        return

    if kind == "admin_flows":
        from .. import admin_control

        await run_in_threadpool(admin_control.admin_control.refresh_from_store)
        return

    if kind == "moderation_report":
        from ..moderation import moderation_service

        report_id = str(payload.get("report_id") or "").strip() or None
        await run_in_threadpool(moderation_service.moderation_service.refresh_from_store, report_id=report_id)
        return

    if kind == "telemetry_invalidate":
        from ..routing.responder_telemetry import invalidate_responder_telemetry

        inv_tid: str | None = str(payload.get("ticket_id") or "").strip() or None
        invalidate_responder_telemetry(inv_tid)
        return

    if kind == "presence_sync":
        from .. import presence_service

        user_id = str(payload.get("user_id") or "").strip()
        if user_id:
            await run_in_threadpool(presence_service.presence_service.sync_user_from_store, user_id)
        return

    _LOGGER.debug("Ignored unknown state_sync kind: %s", kind)


def _publish_sync(channel: str, envelope: dict[str, Any]) -> None:
    redis_client.publish(channel, json.dumps(envelope, separators=(",", ":")))


async def publish_ws_frame(frame: dict[str, Any], *, settings: Settings | None = None) -> None:
    if not is_remote_pubsub_enabled(settings):
        return
    try:
        await run_in_threadpool(_publish_sync, WS_FANOUT_CHANNEL, {"origin": WORKER_ID, "frame": frame})
    except (RedisTransportError, OSError, TimeoutError, RuntimeError, ValueError, TypeError) as exc:
        _LOGGER.debug("Redis WS fanout publish skipped: %s", type(exc).__name__)


def publish_state_sync_now(
    ticket_id: str = "", *, kind: str = "ticket", extra: dict[str, Any] | None = None, settings: Settings | None = None
) -> None:
    """Synchronous publish for threadpool handlers (auth, admin, moderation)."""
    if is_remote_pubsub_enabled(settings):
        publish_state_sync_sync(STATE_SYNC_CHANNEL, WORKER_ID, ticket_id, kind=kind, extra=extra)


async def publish_state_sync(
    ticket_id: str = "", *, kind: str = "ticket", extra: dict[str, Any] | None = None, settings: Settings | None = None
) -> None:
    if is_remote_pubsub_enabled(settings):
        await run_in_threadpool(
            publish_state_sync_sync, STATE_SYNC_CHANNEL, WORKER_ID, ticket_id, kind=kind, extra=extra
        )


async def dispatch_pubsub_payload(
    channel: str, raw_payload: str, *, broadcaster: Any, refresh_fn: Callable[[str], Awaitable[None]]
) -> bool:
    try:
        envelope = json.loads(raw_payload)
    except (TypeError, ValueError):
        return False
    if not isinstance(envelope, dict) or envelope.get("origin") == WORKER_ID:
        return False
    if channel == WS_FANOUT_CHANNEL and isinstance(envelope.get("frame"), dict):
        await broadcaster.send(envelope["frame"], _from_remote=True)
        return True
    if channel == STATE_SYNC_CHANNEL and ("kind" in envelope or isinstance(envelope.get("ticket_id"), str)):
        await dispatch_state_sync_event(envelope, refresh_ticket_fn=refresh_fn)
        return True
    return False


async def _read_resp_async(reader: asyncio.StreamReader) -> Any:
    line = await reader.readline()
    if not line:
        raise ConnectionError("RESP subscriber closed")
    prefix, body = line[:1], line[1:].rstrip(b"\r\n").decode("utf-8", errors="replace")
    if prefix in {b"+", b"-"}:
        return body
    if prefix == b":":
        return int(body)
    if prefix == b"$":
        size = int(body)
        if size < 0:
            return None
        data = await reader.readexactly(size)
        await reader.readexactly(2)
        return data.decode("utf-8", errors="replace")
    if prefix == b"*":
        count = int(body)
        return None if count < 0 else [await _read_resp_async(reader) for _ in range(count)]
    return None


async def run_resp_pubsub_loop(
    redis_url: str,
    *,
    broadcaster: Any,
    refresh_fn: Callable[[str], Awaitable[None]],
) -> None:
    """Best-effort asyncio RESP SUBSCRIBE loop for multi-worker horizontal scale."""
    parsed = urllib.parse.urlparse(redis_url.strip())
    if not parsed.hostname or parsed.scheme not in {"redis", "rediss"}:
        return
    port = int(parsed.port or 6379)
    ssl_ctx = ssl.create_default_context() if parsed.scheme == "rediss" else None
    password = urllib.parse.unquote(parsed.password or "")
    user = urllib.parse.unquote(parsed.username or "default")

    while True:
        writer: asyncio.StreamWriter | None = None
        try:
            reader, writer = await asyncio.open_connection(parsed.hostname, port, ssl=ssl_ctx)
            if password:
                writer.write(encode_resp_command(["AUTH", user, password]))
                await writer.drain()
                await _read_resp_async(reader)
            writer.write(encode_resp_command(["SUBSCRIBE", WS_FANOUT_CHANNEL, STATE_SYNC_CHANNEL]))
            await writer.drain()
            while True:
                msg = await _read_resp_async(reader)
                if isinstance(msg, list) and len(msg) >= 3 and msg[0] == "message":
                    await dispatch_pubsub_payload(
                        str(msg[1]), str(msg[2]), broadcaster=broadcaster, refresh_fn=refresh_fn
                    )
        except asyncio.CancelledError:
            raise
        except (RedisTransportError, OSError, TimeoutError, RuntimeError, ValueError, UnicodeError) as exc:
            _LOGGER.warning("Redis Pub/Sub subscriber reconnecting: %s", type(exc).__name__)
            await asyncio.sleep(2.0)
        finally:
            if writer is not None:
                writer.close()
                with suppress(OSError, asyncio.TimeoutError, RuntimeError):
                    await writer.wait_closed()
