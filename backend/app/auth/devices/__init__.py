"""Cryptographically attested hardware device identity registry & request verifier."""

from .attestation import (
    get_verified_device_id,
    is_direct_local_dev_loopback,
    reset_verified_device_id,
    resolve_local_host_device_id,
    set_verified_device_id,
    verify_request_device_attestation,
)
from .registry import ADMIN_DEVICE_ID_RE, device_registry

__all__ = [
    "ADMIN_DEVICE_ID_RE",
    "device_registry",
    "get_verified_device_id",
    "is_direct_local_dev_loopback",
    "reset_verified_device_id",
    "resolve_local_host_device_id",
    "set_verified_device_id",
    "verify_request_device_attestation",
]
