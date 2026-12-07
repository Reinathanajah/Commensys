"""AES-256-GCM credential vault & HMAC-SHA256 Admin Web package bundler."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
from typing import Any
from collections.abc import Mapping

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from ..config import get_settings
from .flows_state import admin_control

_CRED_AAD = b"commencys-nodered-cred-v1"
_PACKAGE_EXTENSIONS = frozenset({".js", ".css", ".json", ".png", ".jpg", ".jpeg", ".webp", ".svg", ".ico"})


def derive_aes_key(secret: str) -> bytes:
    """Derive deterministic AES-256 key from `credentialSecret`."""
    if not secret:
        raise ValueError("credentialSecret must not be empty.")
    return hashlib.sha256(secret.encode("utf-8")).digest()


def encrypt_credentials(data: Mapping[str, Any], secret: str) -> dict[str, str]:
    """Encrypt node credential map using AES-256-GCM + Commensys AAD."""
    key = derive_aes_key(secret)
    nonce = os.urandom(12)
    plaintext = json.dumps(data, ensure_ascii=False, sort_keys=True).encode("utf-8")
    ct_and_tag = AESGCM(key).encrypt(nonce, plaintext, _CRED_AAD)
    ciphertext = ct_and_tag[:-16]
    tag = ct_and_tag[-16:]
    return {
        "$": f"{nonce.hex()}:{ciphertext.hex()}:{tag.hex()}",
        "alg": "aes-256-gcm",
    }


def decrypt_credentials(envelope: Mapping[str, Any], secret: str) -> dict[str, Any]:
    """Decrypt `{ $: nonce:ct:tag }` envelope and validate GCM auth tag."""
    raw = str(envelope.get("$") or "")
    parts = raw.split(":")
    if len(parts) != 3:
        raise ValueError("Malformed encrypted credentials envelope.")
    nonce = bytes.fromhex(parts[0])
    ciphertext = bytes.fromhex(parts[1])
    tag = bytes.fromhex(parts[2])
    key = derive_aes_key(secret)
    plaintext = AESGCM(key).decrypt(nonce, ciphertext + tag, _CRED_AAD)
    decoded = json.loads(plaintext.decode("utf-8"))
    if not isinstance(decoded, dict):
        raise ValueError("Decrypted credentials must be a JSON object.")
    return decoded


_CAD_ASSETS = frozenset(
    {
        "assets/Komponen_Avatar_crop.png",
        "assets/Komponen_Offline_crop.png",
        "assets/Komponen_Online_crop.png",
        "assets/Komponen_Tangan_crop.png",
        "assets/Logo_Gambar_crop.png",
        "assets/Logo_Title_crop.png",
    }
)


def _is_cad_package_path(rel: str) -> bool:
    if rel == "volunteer.js" or rel.startswith("src/volunteer/"):
        return False
    if rel.startswith("assets/"):
        return rel in _CAD_ASSETS or rel.startswith("assets/vendor/") or rel.endswith(".svg")
    return True


def _collect_web_package_files(web_dir: Path) -> list[dict[str, Any]]:
    root = web_dir.resolve()
    files: list[dict[str, Any]] = []
    for path in sorted(root.rglob("*")):
        if path.is_symlink() or not path.is_file():
            continue
        resolved = path.resolve()
        if not resolved.is_relative_to(root) or resolved.suffix.lower() not in _PACKAGE_EXTENSIONS:
            continue
        rel = resolved.relative_to(root).as_posix()
        if not _is_cad_package_path(rel):
            continue
        raw = resolved.read_bytes()
        files.append({"path": rel, "size": len(raw), "sha256": hashlib.sha256(raw).hexdigest(), "_bytes": raw})
    return files


def _build_manifest_from_entries(entries: list[dict[str, Any]]) -> dict[str, Any]:
    """Menyusun manifest paket Admin Web + tanda tangan HMAC-SHA256 dari entri ter-scan."""
    settings = get_settings()
    canonical = "|".join(f"{item['path']}:{item['sha256']}" for item in entries)
    bundle_sha256 = hashlib.sha256(canonical.encode("utf-8")).hexdigest()
    hmac_sig = hmac.new(
        settings.auth_jwt_secret.get_secret_value().encode("utf-8"),
        bundle_sha256.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    return {
        "package_name": "commencys-admin-web",
        "version": "1.0.0",
        "loopback_default": {
            "uiHost": settings.admin_loopback_host,
            "uiPort": settings.admin_loopback_port,
            "httpAdminRoot": "/",
        },
        "file_count": len(entries),
        "bundle_sha256": bundle_sha256,
        "hmac_signature": hmac_sig,
        "files": [{"path": item["path"], "size": item["size"], "sha256": item["sha256"]} for item in entries],
    }


def get_package_manifest(web_dir: Path) -> dict[str, Any]:
    """Menghasilkan manifest paket Admin Web + tanda tangan HMAC-SHA256."""
    return _build_manifest_from_entries(_collect_web_package_files(web_dir))


def build_package_bundle(web_dir: Path, *, actor_username: str) -> dict[str, Any]:
    """Membungkus seluruh berkas Admin Web ke bundel base64 siap pasang CLI."""
    entries = _collect_web_package_files(web_dir)
    manifest = _build_manifest_from_entries(entries)
    admin_control.record_package_download(username=actor_username, bundle_sha256=manifest["bundle_sha256"])
    return {
        **manifest,
        "files": [
            {
                "path": item["path"],
                "size": item["size"],
                "sha256": item["sha256"],
                "content_base64": base64.b64encode(item["_bytes"]).decode("ascii"),
            }
            for item in entries
        ],
        "default_flows": admin_control.get_flows(),
    }
