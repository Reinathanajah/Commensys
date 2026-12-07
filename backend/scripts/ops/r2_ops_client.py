"""Dedicated SigV4 Cloudflare R2 backup-bucket client (isolated from media R2 credentials)."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
import hashlib
import hmac
import os
import re
from typing import Any
from urllib.parse import quote, urlsplit

import httpx

from backend.app.media.r2_adapter import build_sigv4_headers, normalize_r2_endpoint

_LIST_ENTRY_RE = re.compile(
    r"<Contents>.*?<Key>([^<]+)</Key>.*?<LastModified>([^<]+)</LastModified>.*?</Contents>",
    re.DOTALL,
)


@dataclass(frozen=True)
class BackupR2Config:
    endpoint: str
    bucket: str
    access_key_id: str
    secret_access_key: str

    @property
    def is_configured(self) -> bool:
        return bool(self.endpoint and self.bucket and self.access_key_id and self.secret_access_key)

    @classmethod
    def from_env(cls, env: dict[str, str] | None = None) -> BackupR2Config:
        src = os.environ if env is None else env
        return cls(
            endpoint=str(src.get("BACKUP_R2_ENDPOINT_URL") or "").strip(),
            bucket=str(src.get("BACKUP_R2_BUCKET") or "").strip(),
            access_key_id=str(src.get("BACKUP_R2_ACCESS_KEY_ID") or "").strip(),
            secret_access_key=str(src.get("BACKUP_R2_SECRET_ACCESS_KEY") or "").strip(),
        )


def _hmac_sha256(key: bytes, msg: str) -> bytes:
    return hmac.new(key, msg.encode("utf-8"), hashlib.sha256).digest()


def _build_list_sigv4_headers(
    cfg: BackupR2Config,
    *,
    prefix: str,
    now: datetime | None = None,
) -> tuple[str, dict[str, str]]:
    base = normalize_r2_endpoint(cfg.endpoint, cfg.bucket)
    clean_bucket = cfg.bucket.strip("/")
    clean_prefix = prefix.lstrip("/")
    canonical_query = f"list-type=2&prefix={quote(clean_prefix, safe='~-_.')}"
    url = f"{base}/{clean_bucket}?{canonical_query}"
    parsed = urlsplit(url)

    dt = (now or datetime.now(UTC)).astimezone(UTC)
    amz_date = dt.strftime("%Y%m%dT%H%M%SZ")
    date_stamp = dt.strftime("%Y%m%d")
    payload_hash = hashlib.sha256(b"").hexdigest()

    headers_to_sign = {
        "host": parsed.netloc,
        "x-amz-content-sha256": payload_hash,
        "x-amz-date": amz_date,
    }
    sorted_keys = sorted(headers_to_sign)
    canonical_headers = "".join(f"{k}:{headers_to_sign[k].strip()}\n" for k in sorted_keys)
    signed_headers = ";".join(sorted_keys)
    canonical_uri = quote(parsed.path or "/", safe="/~-_.")
    canonical_request = (
        f"GET\n{canonical_uri}\n{canonical_query}\n{canonical_headers}\n{signed_headers}\n{payload_hash}"
    )
    scope = f"{date_stamp}/auto/s3/aws4_request"
    string_to_sign = (
        f"AWS4-HMAC-SHA256\n{amz_date}\n{scope}\n{hashlib.sha256(canonical_request.encode('utf-8')).hexdigest()}"
    )
    k_date = _hmac_sha256(("AWS4" + cfg.secret_access_key).encode("utf-8"), date_stamp)
    k_region = _hmac_sha256(k_date, "auto")
    k_service = _hmac_sha256(k_region, "s3")
    k_signing = _hmac_sha256(k_service, "aws4_request")
    sig = hmac.new(k_signing, string_to_sign.encode("utf-8"), hashlib.sha256).hexdigest()
    auth = f"AWS4-HMAC-SHA256 Credential={cfg.access_key_id}/{scope}, SignedHeaders={signed_headers}, Signature={sig}"
    return url, {"Authorization": auth, "x-amz-date": amz_date, "x-amz-content-sha256": payload_hash}


class R2BackupClient:
    """Minimal SigV4 client for encrypted database snapshots and manifests."""

    def __init__(
        self,
        cfg: BackupR2Config,
        *,
        transport: httpx.BaseTransport | None = None,
        timeout_s: float = 60.0,
    ) -> None:
        if not cfg.is_configured:
            raise RuntimeError("Backup R2 credentials are incomplete (BACKUP_R2_* env vars required).")
        self.cfg = cfg
        self._client = httpx.Client(timeout=timeout_s, transport=transport)

    def close(self) -> None:
        self._client.close()

    def __enter__(self) -> R2BackupClient:
        return self

    def __exit__(self, *_: Any) -> None:
        self.close()

    def put_object(self, object_key: str, data: bytes, *, content_type: str = "application/octet-stream") -> None:
        url, headers = build_sigv4_headers(
            method="PUT",
            endpoint=self.cfg.endpoint,
            bucket=self.cfg.bucket,
            object_key=object_key,
            access_key=self.cfg.access_key_id,
            secret_key=self.cfg.secret_access_key,
            payload=data,
            content_type=content_type,
        )
        resp = self._client.put(url, headers=headers, content=data)
        if resp.status_code not in {200, 201, 204}:
            raise RuntimeError(f"Backup R2 PUT {object_key} failed with HTTP {resp.status_code}")

    def get_object(self, object_key: str) -> bytes:
        url, headers = build_sigv4_headers(
            method="GET",
            endpoint=self.cfg.endpoint,
            bucket=self.cfg.bucket,
            object_key=object_key,
            access_key=self.cfg.access_key_id,
            secret_key=self.cfg.secret_access_key,
        )
        resp = self._client.get(url, headers=headers)
        if resp.status_code != 200:
            raise RuntimeError(f"Backup R2 GET {object_key} failed with HTTP {resp.status_code}")
        return resp.content

    def delete_object(self, object_key: str) -> bool:
        url, headers = build_sigv4_headers(
            method="DELETE",
            endpoint=self.cfg.endpoint,
            bucket=self.cfg.bucket,
            object_key=object_key,
            access_key=self.cfg.access_key_id,
            secret_key=self.cfg.secret_access_key,
        )
        resp = self._client.delete(url, headers=headers)
        return resp.status_code in {200, 202, 204, 404}

    def list_objects(self, prefix: str = "backups/postgres/") -> list[tuple[str, datetime]]:
        url, headers = _build_list_sigv4_headers(self.cfg, prefix=prefix)
        resp = self._client.get(url, headers=headers)
        if resp.status_code != 200:
            raise RuntimeError(f"Backup R2 LIST {prefix} failed with HTTP {resp.status_code}")
        text = resp.content.decode("utf-8", errors="replace")
        entries: list[tuple[str, datetime]] = []
        for match in _LIST_ENTRY_RE.finditer(text):
            key = match.group(1).strip()
            raw_ts = match.group(2).strip().replace("Z", "+00:00")
            try:
                ts = datetime.fromisoformat(raw_ts).astimezone(UTC)
            except ValueError:
                ts = datetime.now(UTC)
            entries.append((key, ts))
        return sorted(entries, key=lambda item: item[1], reverse=True)

    def prune_expired_backups(
        self,
        *,
        prefix: str = "backups/postgres/",
        retention_days: int = 30,
        now: datetime | None = None,
    ) -> list[str]:
        cutoff = (now or datetime.now(UTC)).astimezone(UTC) - timedelta(days=max(1, int(retention_days)))
        deleted: list[str] = []
        for key, modified_at in self.list_objects(prefix=prefix):
            if key.endswith("tombstones-latest.json.age"):
                continue
            if modified_at < cutoff and self.delete_object(key):
                deleted.append(key)
        return deleted
