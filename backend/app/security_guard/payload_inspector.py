"""Recursive JSON payload safety inspector, bounded request body guards, & text sanitizer."""

from __future__ import annotations

import json as json_lib
import math
import re
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse

from .rate_limiter import security_telemetry

PROTOTYPE_POLLUTION_KEYS = frozenset({"__proto__", "constructor", "prototype"})
MAX_PAYLOAD_DEPTH = 8
MAX_INSPECTED_NODES = 500
MAX_STRING_INSPECT_LEN = 10_000
MAX_MEDIA_LEN = 16_000_000
JSON_THREADPOOL_THRESHOLD_BYTES = 65_536
MAX_JSON_BODY_BYTES = max(18 * 1024 * 1024, MAX_MEDIA_LEN + 2 * 1024 * 1024)

_LARGE_MEDIA_KEYS = frozenset(
    {
        "photo_data",
        "voice_data",
        "photoData",
        "voiceData",
        "avatar_data",
        "data_base64",
        "content_base64",
        "ciphertext",
        "encryptedPayload",
        "encrypted_payload",
        "media_url",
        "mediaUrl",
        "url",
        "description",
        "narrative",
        "bundle",
        "sdp",
        "candidate",
    }
)
_OPAQUE_CRYPTO_KEYS = frozenset(
    {
        "ciphertext",
        "iv",
        "sig",
        "nonce",
        "tag",
        "code",
        "state",
        "photo_data",
        "voice_data",
        "photoData",
        "voiceData",
        "data_base64",
        "content_base64",
        "encryptedPayload",
        "encrypted_payload",
        "credentialSecret",
    }
)
# Exclude SVG/XML from image bypass so active scripts cannot skip ingress checks.
_SAFE_IMAGE_SUB = r"(?:png|jpeg|jpg|webp|gif)"
_SAFE_MEDIA_SUB = r"(?:mp4|webm|ogg|wav|mpeg|mp3|aac|x-m4a|x-wav)"
_DATA_MEDIA_RE = re.compile(
    rf"^data:(?:image/{_SAFE_IMAGE_SUB}|(?:video|audio)/{_SAFE_MEDIA_SUB});base64,[A-Za-z0-9+/=\s]+$",
    re.IGNORECASE,
)
SQL_INJECTION_PATTERN = re.compile(
    r"(?:\bunion\s+(?:all\s+)?select\b|\bdrop\s+table\b|\balter\s+table\b|"
    r"\bexec(?:\s|\+)+(?:s|x)p_|\bwaitfor\s+delay\b|;\s*(?:drop|delete|insert|update|alter)\b)",
    re.IGNORECASE,
)
SQL_LOGIC_BYPASS_PATTERN = re.compile(
    r"(?:'|%27)\s*(?:or|and)\s*['\"]?[a-z0-9_]+['\"]?\s*=\s*['\"]?[a-z0-9_]+",
    re.IGNORECASE,
)
XSS_SCRIPT_PATTERN = re.compile(
    r"<script[\s/>]|</script>|javascript\s*:|vbscript\s*:|data\s*:\s*text/html|"
    r"<iframe[\s/>]|<object[\s/>]|<embed[\s/>]|\bon[a-z]{3,20}\s*=",
    re.IGNORECASE,
)


def inspect_payload_safety(
    obj: Any,
    *,
    depth: int = 0,
    max_string_len: int = MAX_STRING_INSPECT_LEN,
    skip_pattern_regex: bool = False,
    _state: dict[str, int] | None = None,
) -> tuple[bool, str | None]:
    state = _state if _state is not None else {"nodes": 0}
    if depth > MAX_PAYLOAD_DEPTH:
        return False, "Payload depth exceeds allowed limits."
    state["nodes"] += 1
    if state["nodes"] > MAX_INSPECTED_NODES:
        return False, "Payload complexity exceeds allowed limits."
    if isinstance(obj, float) and (not math.isfinite(obj)):
        return True, None
    if isinstance(obj, str):
        is_data_url = bool(_DATA_MEDIA_RE.match(obj)) or (
            obj.startswith(("data:image/", "data:audio/", "data:video/"))
            and "svg" not in obj[:40].lower()
            and "html" not in obj[:40].lower()
        )
        limit = MAX_MEDIA_LEN if is_data_url else max_string_len
        if len(obj) > limit:
            return False, "Field length exceeds maximum security limit."
        if not skip_pattern_regex and not is_data_url:
            text = re.sub(_DATA_MEDIA_RE, "", obj) if ";base64," in obj else obj
            if XSS_SCRIPT_PATTERN.search(text):
                return False, "Disallowed script injection detected."
            if SQL_INJECTION_PATTERN.search(text) or SQL_LOGIC_BYPASS_PATTERN.search(text):
                return False, "Disallowed SQL injection pattern detected."
        return True, None
    if isinstance(obj, list):
        for item in obj:
            ok, reason = inspect_payload_safety(
                item,
                depth=depth + 1,
                max_string_len=max_string_len,
                skip_pattern_regex=skip_pattern_regex,
                _state=state,
            )
            if not ok:
                return False, reason
        return True, None
    if isinstance(obj, Mapping):
        for raw_key, value in obj.items():
            key = str(raw_key)
            if key in PROTOTYPE_POLLUTION_KEYS or "__proto__" in key:
                return False, "Prototype pollution attempt detected."
            is_vault_envelope = key == "$" and str(obj.get("alg") or "") == "aes-256-gcm"
            if (key.startswith("$") and not is_vault_envelope) or "." in key:
                return False, "Operator injection attempt detected."
            child_len = MAX_MEDIA_LEN if key in _LARGE_MEDIA_KEYS else max_string_len
            is_media = isinstance(value, str) and bool(_DATA_MEDIA_RE.match(value))
            child_skip = skip_pattern_regex or key in _OPAQUE_CRYPTO_KEYS or is_media
            ok, reason = inspect_payload_safety(
                value, depth=depth + 1, max_string_len=child_len, skip_pattern_regex=child_skip, _state=state
            )
            if not ok:
                return False, reason
        return True, None
    return True, None


def inspect_and_sanitize_text(text: str | None, *, max_len: int = 4000, field_name: str = "text") -> str:
    """Reject null bytes / control-char smuggling and clamp length."""
    if "\x00" in (text or ""):
        raise HTTPException(status_code=422, detail=f"Null bytes forbidden in {field_name}.")
    cleaned = "".join(ch for ch in (text or "").strip() if ch in ("\n", "\t") or ord(ch) >= 32)
    if len(cleaned) > max_len:
        raise HTTPException(status_code=422, detail=f"{field_name} exceeds maximum length ({max_len}).")
    return cleaned


def _parse_content_length(request: Request) -> int | None:
    raw = request.headers.get("content-length")
    if raw is None:
        return None
    stripped = raw.strip()
    return int(stripped) if stripped.isdigit() else None


def _inspect_json_bytes_sync(raw_body: bytes) -> tuple[bool, str | None]:
    try:
        parsed: Any = json_lib.loads(raw_body)
    except ValueError:
        return True, None
    return inspect_payload_safety(parsed)


async def inspect_json_body_safely(request: Request) -> Response | None:
    """Enforce JSON size cap before buffering and offload large AST inspections off the loop."""
    if request.method.upper() not in {"POST", "PUT", "PATCH", "DELETE"}:
        return None
    if "application/json" not in (request.headers.get("content-type") or "").lower():
        return None
    content_length = _parse_content_length(request)
    if content_length is not None and content_length > MAX_JSON_BODY_BYTES:
        security_telemetry.inc("blocked_payloads")
        return JSONResponse(status_code=413, content={"detail": "JSON payload exceeds maximum size limit."})
    raw_body = await request.body()
    if not raw_body:
        return None
    if len(raw_body) > MAX_JSON_BODY_BYTES:
        security_telemetry.inc("blocked_payloads")
        return JSONResponse(status_code=413, content={"detail": "JSON payload exceeds maximum size limit."})
    if len(raw_body) > JSON_THREADPOOL_THRESHOLD_BYTES:
        safe, reason = await run_in_threadpool(_inspect_json_bytes_sync, raw_body)
    else:
        safe, reason = _inspect_json_bytes_sync(raw_body)
    if not safe:
        security_telemetry.inc("blocked_payloads")
        return JSONResponse(status_code=400, content={"detail": f"Malicious payload rejected: {reason}"})
    return None


async def read_bounded_body(request: Request, max_bytes: int, *, detail: str) -> bytes:
    """Stream request bytes incrementally and abort before RAM spikes past max_bytes."""
    content_length = _parse_content_length(request)
    if content_length is not None and content_length > max_bytes:
        raise HTTPException(status_code=413, detail=detail)
    buf = bytearray()
    async for chunk in request.stream():
        if not chunk:
            continue
        if len(buf) + len(chunk) > max_bytes:
            raise HTTPException(status_code=413, detail=detail)
        buf.extend(chunk)
    return bytes(buf)
