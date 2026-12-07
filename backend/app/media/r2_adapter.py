"""Zero-boto3 AWS SigV4 HTTP adapter for Cloudflare R2 media object offload and retrieval."""

from __future__ import annotations

from datetime import datetime, UTC
import hashlib
import hmac
import logging
import threading
from typing import Any
from urllib.parse import quote, urlsplit

import httpx

from ..config import Settings, get_settings
from ..persistence.storage import StateStorageError

_LOGGER = logging.getLogger("commencys.media.r2")
_TRANSPORT_OVERRIDE: httpx.BaseTransport | None = None
_R2_TIMEOUT_S = 15.0
_CLIENT_LOCK = threading.Lock()
_SHARED_CLIENT: httpx.Client | None = None


def normalize_r2_endpoint(endpoint: str, bucket: str) -> str:
    """Normalize R2_API_ENDPOINT so a trailing /<bucket> suffix is never duplicated."""
    raw = (endpoint or "").strip().rstrip("/")
    if not raw:
        return ""
    parsed = urlsplit(raw)
    path = parsed.path.rstrip("/")
    clean_bucket = (bucket or "").strip("/")
    if clean_bucket and path.endswith(f"/{clean_bucket}"):
        path = path[: -len(f"/{clean_bucket}")].rstrip("/")
    return f"{parsed.scheme}://{parsed.netloc}{path}"


def _hmac_sha256(key: bytes, msg: str) -> bytes:
    return hmac.new(key, msg.encode("utf-8"), hashlib.sha256).digest()


def build_sigv4_headers(
    *,
    method: str,
    endpoint: str,
    bucket: str,
    object_key: str,
    access_key: str,
    secret_key: str,
    payload: bytes = b"",
    content_type: str | None = None,
    now: datetime | None = None,
) -> tuple[str, dict[str, str]]:
    """Return (request_url, signed_headers) using AWS4-HMAC-SHA256 (region=auto, service=s3)."""
    base = normalize_r2_endpoint(endpoint, bucket)
    clean_key = object_key.lstrip("/")
    clean_bucket = bucket.strip("/")
    url = f"{base}/{clean_bucket}/{clean_key}"
    parsed = urlsplit(url)

    dt = (now or datetime.now(UTC)).astimezone(UTC)
    amz_date = dt.strftime("%Y%m%dT%H%M%SZ")
    date_stamp = dt.strftime("%Y%m%d")
    payload_hash = hashlib.sha256(payload).hexdigest()

    headers_to_sign: dict[str, str] = {
        "host": parsed.netloc,
        "x-amz-content-sha256": payload_hash,
        "x-amz-date": amz_date,
    }
    if content_type:
        headers_to_sign["content-type"] = content_type

    sorted_keys = sorted(headers_to_sign)
    canonical_headers = "".join(f"{k}:{headers_to_sign[k].strip()}\n" for k in sorted_keys)
    signed_headers = ";".join(sorted_keys)
    canonical_uri = quote(parsed.path or "/", safe="/~-_.")
    canonical_request = f"{method.upper()}\n{canonical_uri}\n\n{canonical_headers}\n{signed_headers}\n{payload_hash}"

    scope = f"{date_stamp}/auto/s3/aws4_request"
    string_to_sign = (
        f"AWS4-HMAC-SHA256\n{amz_date}\n{scope}\n{hashlib.sha256(canonical_request.encode('utf-8')).hexdigest()}"
    )

    k_date = _hmac_sha256(("AWS4" + secret_key).encode("utf-8"), date_stamp)
    k_region = _hmac_sha256(k_date, "auto")
    k_service = _hmac_sha256(k_region, "s3")
    k_signing = _hmac_sha256(k_service, "aws4_request")
    signature = hmac.new(k_signing, string_to_sign.encode("utf-8"), hashlib.sha256).hexdigest()

    auth_header = (
        f"AWS4-HMAC-SHA256 Credential={access_key}/{scope}, SignedHeaders={signed_headers}, Signature={signature}"
    )
    out = {
        "Authorization": auth_header,
        "x-amz-date": amz_date,
        "x-amz-content-sha256": payload_hash,
    }
    if content_type:
        out["Content-Type"] = content_type
    return url, out


def set_r2_transport_for_tests(transport: httpx.BaseTransport | None) -> None:
    """Allow offline httpx.MockTransport injection without altering production HTTP behavior."""
    global _TRANSPORT_OVERRIDE, _SHARED_CLIENT
    with _CLIENT_LOCK:
        _TRANSPORT_OVERRIDE = transport
        if _SHARED_CLIENT is not None:
            _SHARED_CLIENT.close()
            _SHARED_CLIENT = None


def r2_object_key(kind: str, media_id: str, extension: str) -> str:
    ext = extension if extension.startswith(".") else f".{extension}"
    return f"media/{kind.strip().lower()}/{media_id}{ext}"


def _open_client(client: httpx.Client | None) -> tuple[httpx.Client, bool]:
    global _SHARED_CLIENT
    if client is not None:
        return client, False
    with _CLIENT_LOCK:
        if _SHARED_CLIENT is None or _SHARED_CLIENT.is_closed:
            limits = httpx.Limits(max_keepalive_connections=8, max_connections=16)
            _SHARED_CLIENT = httpx.Client(timeout=_R2_TIMEOUT_S, transport=_TRANSPORT_OVERRIDE, limits=limits)
        return _SHARED_CLIENT, False


def _signed_request(
    method: str,
    object_key: str,
    *,
    payload: bytes = b"",
    content_type: str | None = None,
    settings: Settings | None = None,
    client: httpx.Client | None = None,
) -> httpx.Response:
    cfg = settings or get_settings()
    if not cfg.is_r2_configured:
        raise RuntimeError("Cloudflare R2 is not configured.")
    raw_ak = cfg.r2_access_key_id
    raw_sk = cfg.r2_secret_access_key
    access_key = raw_ak.get_secret_value() if hasattr(raw_ak, "get_secret_value") else str(raw_ak)
    secret_key = raw_sk.get_secret_value() if hasattr(raw_sk, "get_secret_value") else str(raw_sk)
    url, headers = build_sigv4_headers(
        method=method,
        endpoint=cfg.r2_api_endpoint,
        bucket=cfg.r2_bucket_name,
        object_key=object_key,
        access_key=access_key,
        secret_key=secret_key,
        payload=payload,
        content_type=content_type,
    )
    http_client, owns = _open_client(client)
    try:
        return http_client.request(method, url, headers=headers, content=payload if payload else None)
    finally:
        if owns:
            http_client.close()


def r2_put_object(
    *,
    kind: str,
    media_id: str,
    extension: str,
    mime_type: str,
    data: bytes,
    settings: Settings | None = None,
    client: httpx.Client | None = None,
) -> str:
    key = r2_object_key(kind, media_id, extension)
    resp = _signed_request("PUT", key, payload=data, content_type=mime_type, settings=settings, client=client)
    if resp.status_code not in {200, 201, 204}:
        raise RuntimeError(f"R2 PUT failed with HTTP {resp.status_code}")
    return key


def r2_get_object(object_key: str, *, settings: Settings | None = None, client: httpx.Client | None = None) -> bytes:
    resp = _signed_request("GET", object_key, settings=settings, client=client)
    if resp.status_code != 200:
        raise RuntimeError(f"R2 GET failed with HTTP {resp.status_code}")
    return resp.content


def r2_delete_object(object_key: str, *, settings: Settings | None = None, client: httpx.Client | None = None) -> bool:
    resp = _signed_request("DELETE", object_key, settings=settings, client=client)
    if resp.status_code in {200, 202, 204, 404}:
        return True
    _LOGGER.warning("R2 DELETE returned HTTP %s for %s", resp.status_code, object_key)
    return False


def delete_store_r2_object(blob_store: Any, media_id: str) -> None:
    """Best-effort remove linked R2 object before DB metadata row deletion."""
    if blob_store is None or not hasattr(blob_store, "load_media_entry"):
        return
    try:
        entry = blob_store.load_media_entry(media_id)
        if (
            entry
            and entry.get("storage_provider") == "cloudflare_r2"
            and entry.get("object_key")
            and get_settings().is_r2_configured
        ):
            r2_delete_object(str(entry["object_key"]))
    except (httpx.HTTPError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
        _LOGGER.warning("R2 media delete failed for %s: %s", media_id, type(exc).__name__)


def resolve_store_media_bytes(blob_store: Any, media_id: str) -> tuple[bytes, str] | None:
    """Resolve media bytes from blob_store row, hydrating remote R2 pointers cleanly."""
    if blob_store is None:
        return None
    if hasattr(blob_store, "load_media_entry"):
        entry = blob_store.load_media_entry(media_id)
        if entry is None:
            return None
        mime = str(entry["mime_type"])
        raw = bytes(entry.get("data") or b"")
        if not raw and entry.get("storage_provider") == "cloudflare_r2" and entry.get("object_key"):
            raw = r2_get_object(str(entry["object_key"]))
        return (raw, mime) if raw and mime else None
    if hasattr(blob_store, "load_media_blob"):
        return blob_store.load_media_blob(media_id)
    return None
