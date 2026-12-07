"""Request ContextVar binding, cryptographic verification, & strict loopback fallback."""

from __future__ import annotations

from contextvars import ContextVar, Token
import hashlib
import logging
from pathlib import Path
import platform
import socket
import subprocess
import sys
from typing import Any

from fastapi import Request

from backend.app.security_guard.client_resolver import clean_ip_string, is_loopback_ip
from .registry import ADMIN_DEVICE_ID_RE, device_registry

_LOGGER = logging.getLogger("commencys.auth.devices")
_VERIFIED_DEVICE_ID: ContextVar[str | None] = ContextVar("commencys_verified_device_id", default=None)
_IS_LOCAL_DEV_LOOPBACK: ContextVar[bool] = ContextVar("commencys_is_local_dev_loopback", default=False)
_CACHED_LOCAL_HOST_DEVICE_ID: str | None = None
_PROXY_FORWARD_HEADERS = ("x-forwarded-for", "cf-connecting-ip", "x-real-ip", "forwarded")


def get_verified_device_id() -> str | None:
    return _VERIFIED_DEVICE_ID.get()


def bind_local_dev_device_if_unset() -> None:
    """Attach local host AD<hex> device ID for unproxied local dev Admin actions only."""
    if _VERIFIED_DEVICE_ID.get() is None and _IS_LOCAL_DEV_LOOPBACK.get():
        local_id = resolve_local_host_device_id()
        if local_id:
            set_verified_device_id(local_id)


def set_verified_device_id(device_id: str | None) -> Token[str | None]:
    clean = str(device_id or "").strip().upper()
    return _VERIFIED_DEVICE_ID.set(clean if ADMIN_DEVICE_ID_RE.match(clean) else None)


def reset_verified_device_id(token: Token[str | None]) -> None:
    _VERIFIED_DEVICE_ID.reset(token)


def _read_os_hardware_uuid() -> str:
    if sys.platform == "win32":
        try:
            import winreg

            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Microsoft\Cryptography") as key:
                val, _ = winreg.QueryValueEx(key, "MachineGuid")
                if val:
                    return str(val).strip()
        except OSError as exc:
            _LOGGER.debug("Windows MachineGuid lookup skipped: %s", type(exc).__name__)
    elif sys.platform == "darwin":
        try:
            out = subprocess.check_output(
                ["/usr/sbin/ioreg", "-rd1", "-c", "IOPlatformExpertDevice"], text=True, timeout=1.5
            )
            for line in out.splitlines():
                if "IOPlatformUUID" in line and "=" in line:
                    return line.split("=", 1)[1].strip().strip('"')
        except (OSError, subprocess.SubprocessError) as exc:
            _LOGGER.debug("macOS IOPlatformUUID lookup skipped: %s", type(exc).__name__)
    else:
        for candidate in ("/sys/class/dmi/id/product_uuid", "/etc/machine-id", "/var/lib/dbus/machine-id"):
            try:
                raw = Path(candidate).read_text(encoding="utf-8", errors="ignore").strip()
                if raw:
                    return raw
            except OSError:
                continue
    return ""


def _arch_label() -> str:
    raw = platform.machine().strip().lower()
    if raw in {"amd64", "x86_64"}:
        return "x64"
    if raw in {"aarch64", "arm64"}:
        return "arm64"
    return raw or "unknown"


def resolve_local_host_device_id() -> str | None:
    """Compute irreversible SHA-256 AD<hex> ID matching Node Admin CLI hardware bridge."""
    global _CACHED_LOCAL_HOST_DEVICE_ID
    if _CACHED_LOCAL_HOST_DEVICE_ID is not None:
        return _CACHED_LOCAL_HOST_DEVICE_ID
    hw_uuid = _read_os_hardware_uuid().lower()
    hostname = (socket.gethostname() or platform.node() or "").strip().upper()
    if not hw_uuid and not hostname:
        return None
    plat = "win32" if sys.platform == "win32" else ("darwin" if sys.platform == "darwin" else sys.platform)
    seed = f"commensys:admin-device:v1|{hw_uuid}|{hostname}|{plat}|{_arch_label()}"
    digest = hashlib.sha256(seed.encode("utf-8")).hexdigest()[:10].upper()
    _CACHED_LOCAL_HOST_DEVICE_ID = f"AD{digest}"
    return _CACHED_LOCAL_HOST_DEVICE_ID


def is_direct_local_dev_loopback(request: Request, settings: Any) -> bool:
    """Allow host hardware fallback ONLY for unproxied non-test local loopback dev."""
    if getattr(settings, "is_production_env", False):
        return False
    peer = clean_ip_string(request.client.host if request.client else "")
    if not peer or peer.lower() == "testclient" or not is_loopback_ip(peer):
        return False
    host_hdr = (request.headers.get("host") or "").split(":")[0].strip().lower()
    if host_hdr and not is_loopback_ip(host_hdr):
        return False
    return not any(request.headers.get(h) for h in _PROXY_FORWARD_HEADERS)


def verify_request_device_attestation(request: Request, settings: Any) -> tuple[bool, str | None, str | None]:
    """Verify Ed25519 Admin CLI attestation headers; fail closed on any spoofing attempt."""
    dev_id = (request.headers.get("x-admin-device-id") or "").strip()
    sig = (request.headers.get("x-admin-device-sig") or "").strip()
    ts_raw = (request.headers.get("x-admin-device-ts") or "").strip()
    nonce = (request.headers.get("x-admin-device-nonce") or "").strip()

    if not any((dev_id, sig, ts_raw, nonce)):
        return True, None, None

    # Allow /register to carry unverified candidate headers while endpoint validates Bearer + key pinning.
    path_only = request.url.path
    if path_only == "/api/admin/devices/register" and not sig:
        return True, None, None

    if not all((dev_id, sig, ts_raw, nonce)):
        return False, None, "incomplete_device_attestation"

    path_query = f"{path_only}?{request.url.query}" if request.url.query else path_only
    ok, result = device_registry.verify_signed_request(
        device_id=dev_id,
        ts_raw=ts_raw,
        nonce=nonce,
        signature=sig,
        method=request.method,
        path_query=path_query,
    )
    if not ok:
        return False, None, result
    return True, result, None
