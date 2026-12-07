"""Upstash REST /pipeline and RESP remote transport dispatcher."""

from __future__ import annotations

import http.client
import json
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

from .resp_wire import RedisTransportError, execute_resp_batch, is_quota_error_message


class RedisRemoteTransport:
    """Executes Redis commands via Upstash REST /pipeline or TLS/TCP RESP protocol."""

    def __init__(
        self,
        *,
        redis_url: str = "",
        rest_url: str = "",
        rest_token: str = "",
        timeout_s: float = 1.5,
    ) -> None:
        self.redis_url = redis_url.strip()
        self.rest_url = rest_url.strip().rstrip("/")
        self.rest_token = rest_token.strip()
        self.timeout_s = max(0.1, float(timeout_s))

        if not self.rest_url and self.redis_url:
            parsed = urllib.parse.urlparse(self.redis_url)
            if parsed.hostname and parsed.hostname.endswith(".upstash.io") and parsed.password:
                self.rest_url = f"https://{parsed.hostname}"
                if not self.rest_token:
                    self.rest_token = parsed.password

    @property
    def is_configured(self) -> bool:
        return bool(self.redis_url or (self.rest_url and self.rest_token))

    def execute_batch(self, commands: list[list[Any]], *, timeout_s: float | None = None) -> list[Any]:
        if not commands:
            return []
        eff_timeout = timeout_s if timeout_s is not None else self.timeout_s
        if self.rest_url and self.rest_token:
            return self._execute_rest_pipeline(commands, timeout_s=eff_timeout)
        if self.redis_url:
            return execute_resp_batch(self.redis_url, commands, timeout_s=eff_timeout)
        raise RedisTransportError("Redis remote transport is not configured")

    def execute_command(self, *args: Any, timeout_s: float | None = None) -> Any:
        res = self.execute_batch([list(args)], timeout_s=timeout_s)
        return res[0] if res else None

    def _execute_rest_pipeline(self, commands: list[list[Any]], *, timeout_s: float) -> list[Any]:
        target_url = f"{self.rest_url}/pipeline"
        if not target_url.startswith(("https://", "http://")):
            raise RedisTransportError("Redis REST URL must use http or https scheme")
        payload = json.dumps([[str(x) for x in cmd] for cmd in commands]).encode("utf-8")
        req = urllib.request.Request(  # noqa: S310
            target_url,
            data=payload,
            headers={
                "Authorization": f"Bearer {self.rest_token}",
                "Content-Type": "application/json",
                "Accept": "application/json",
                "User-Agent": "commensys-redis-client/1.0",
            },
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout_s) as resp:  # nosec B310  # noqa: S310
                items = json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            err_body = exc.read().decode("utf-8", errors="ignore")
            raise RedisTransportError(
                f"Redis REST HTTP {exc.code}: {err_body[:120]}".rstrip(": "),
                is_quota_error=(exc.code == 429 or is_quota_error_message(err_body)),
            ) from exc
        except (
            urllib.error.URLError,
            http.client.HTTPException,
            OSError,
            TimeoutError,
            ValueError,
            UnicodeError,
        ) as exc:
            raise RedisTransportError(f"{type(exc).__name__}: {exc}") from exc

        results: list[Any] = []
        for item in items:
            if isinstance(item, dict) and item.get("error"):
                err_msg = str(item["error"])
                raise RedisTransportError(err_msg, is_quota_error=is_quota_error_message(err_msg))
            results.append(item.get("result") if isinstance(item, dict) else item)
        return results
