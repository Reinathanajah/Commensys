from __future__ import annotations

import hashlib
import hmac
import os
import secrets

_SEED_HASH_CACHE: dict[tuple[str, str, int], str] = {}


def _scrypt_cost_n() -> int:
    # Lower cost strictly in test suites (`COMMENCYS_FAST_TEST_KDF=1`) to avoid pytest stalls;
    # production runtime always uses N = 2**14.
    if os.environ.get("COMMENCYS_FAST_TEST_KDF") == "1":
        return 2**10
    return 2**14


def hash_password(password: str, *, salt_hex: str | None = None) -> str:
    n = _scrypt_cost_n()
    if salt_hex:
        cache_key = (password, salt_hex, n)
        cached = _SEED_HASH_CACHE.get(cache_key)
        if cached is not None:
            return cached
    salt = bytes.fromhex(salt_hex) if salt_hex else secrets.token_bytes(16)
    derived = hashlib.scrypt(password.encode("utf-8"), salt=salt, n=n, r=8, p=1, dklen=32)
    encoded = f"scrypt${salt.hex()}${derived.hex()}" if n == 2**14 else f"scryptn${n}${salt.hex()}${derived.hex()}"
    if salt_hex:
        _SEED_HASH_CACHE[(password, salt_hex, n)] = encoded
    return encoded


def verify_password(password: str, stored_hash: str) -> bool:
    parts = stored_hash.split("$")
    if len(parts) == 3 and parts[0] == "scrypt":
        n_cost = 2**14
        _, salt_hex, expected_hex = parts
    elif len(parts) == 4 and parts[0] == "scryptn":
        try:
            n_cost = int(parts[1])
        except ValueError:
            return False
        _, _, salt_hex, expected_hex = parts
    else:
        return False
    try:
        candidate = hashlib.scrypt(
            password.encode("utf-8"),
            salt=bytes.fromhex(salt_hex),
            n=n_cost,
            r=8,
            p=1,
            dklen=32,
        )
        return hmac.compare_digest(candidate.hex(), expected_hex)
    except ValueError:
        return False
