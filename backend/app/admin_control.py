# Layanan kontrol Admin Web ala Node-RED:
#   - Enkripsi rahasia flow/node ala Node-RED `flows_cred.json` (AES-256-GCM)
#   - Registry & pembungkusan paket Admin Web terlindungi (/api/admin/package/*)
#   - Graph Topology nyata User <-> Incident <-> Volunteer <-> Laya <-> Security Gateway
#   - Remote Control & Safe Laya Server Probe (anti-SSRF)
"""Fasad kompatibilitas untuk paket `backend.app.admin`."""

from .admin import (
    AdminControlState,
    admin_control,
    build_live_topology_graph,
    build_package_bundle,
    decrypt_credentials,
    default_flows,
    derive_aes_key,
    encrypt_credentials,
    get_package_manifest,
    render_dynamic_cad_shell,
    stream_dynamic_cad_shell,
)

__all__ = [
    "AdminControlState",
    "admin_control",
    "build_live_topology_graph",
    "build_package_bundle",
    "decrypt_credentials",
    "default_flows",
    "derive_aes_key",
    "encrypt_credentials",
    "get_package_manifest",
    "render_dynamic_cad_shell",
    "stream_dynamic_cad_shell",
]
