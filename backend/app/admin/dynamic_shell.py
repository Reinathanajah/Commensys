"""Dynamic streaming entry shell builders and ordered CAD script manifest (zero static HTML files)."""

from __future__ import annotations

from collections.abc import Iterator

from fastapi.responses import StreamingResponse

CAD_SCRIPT_ORDER: tuple[str, ...] = (
    "/leaflet.js",
    "/src/core/sanitize.js",
    "/src/core/security/session_store.js",
    "/src/core/security/auth_client.js",
    "/src/core/security.js",
    "/src/core/bridge/payload_mappers.js",
    "/src/core/api_bridge.js",
    "/src/core/audio.js",
    "/src/core/toast.js",
    "/src/core/icons.js",
    "/src/core/bus/incident_create.js",
    "/src/core/bus/incident_transitions.js",
    "/src/core/event_bus.js",
    "/src/cad/shell/cad_state.js",
    "/src/cad/shell/cad_motion.js",
    "/src/cad/cad_account_moderation.js",
    "/src/cad/cad_formatters.js",
    "/src/cad/triage/cad_telemetry_bridge.js",
    "/src/cad/triage/dbscan_cluster_view.js",
    "/src/cad/moderation/moderation_party_card.js",
    "/src/cad/moderation/account_moderation_view.js",
    "/src/cad/moderation/moderation_bindings.js",
    "/src/cad/moderation/actor_block_dialog.js",
    "/src/cad/users/cad_find_user_view.js",
    "/src/cad/users/cad_find_user_bindings.js",
    "/src/cad/users/cad_broadcast_message_view.js",
    "/src/cad/users/cad_broadcast_message_bindings.js",
    "/src/cad/users/cad_direct_message_view.js",
    "/src/cad/users/cad_direct_message_bindings.js",
    "/src/cad/triage/cad_incident_mapper.js",
    "/src/cad/socket/cad_ws_router.js",
    "/src/cad/socket/cad_ws_client.js",
    "/src/cad/triage/cad_hitl_actions.js",
    "/src/cad/triage/cad_hitl_panel.js",
    "/src/cad/triage/cad_triage_bindings.js",
    "/src/cad/queue/cad_location_filter_view.js",
    "/src/cad/queue/cad_auto_locate.js",
    "/src/cad/queue/cad_location_spatial.js",
    "/src/cad/queue/cad_location_filter_bindings.js",
    "/src/cad/queue/cad_queue_controller.js",
    "/src/cad/cards/cad_inline_forms.js",
    "/src/cad/cards/cad_reporter_profile_card.js",
    "/src/cad/cards/cad_ticket_volunteers_section.js",
    "/src/cad/cad_cards.js",
    "/src/cad/detail/cad_media_lightbox.js",
    "/src/cad/detail/cad_detail_sections.js",
    "/src/cad/cad_detail_panel.js",
    "/src/cad/security/security_graph_view.js",
    "/src/cad/security/admin_controls_view.js",
    "/src/cad/security/rate_limit_monitor.js",
    "/src/cad/security/audit_explorer_view.js",
    "/src/cad/security/security_events.js",
    "/src/cad/cad_security_graph.js",
    "/src/cad/audit/cad_triage_modal.js",
    "/src/cad/audit/cad_audit_formatter.js",
    "/src/cad/cad_audit_triage.js",
    "/src/cad/map/cad_map_markers.js",
    "/src/cad/map/cad_map_overlays.js",
    "/src/cad/map/cad_map_routing.js",
    "/src/cad/map/cad_map_controls.js",
    "/src/cad/cad_map.js",
    "/src/cad/bindings/cad_inline_editors.js",
    "/assets/vendor/livekit-client.umd.min.js",
    "/src/cad/calls/cad_call_media.js",
    "/src/cad/calls/cad_call_renegotiate.js",
    "/src/cad/calls/cad_call_livekit.js",
    "/src/cad/calls/cad_call_group_ops.js",
    "/src/cad/calls/cad_call_stage_view.js",
    "/src/cad/calls/cad_call_lego_drag.js",
    "/src/cad/calls/cad_call_lego_store.js",
    "/src/cad/calls/cad_call_ui.js",
    "/src/cad/calls/cad_voice_call.js",
    "/src/cad/bindings/cad_moderation_bindings.js",
    "/src/cad/bindings/cad_reporter_delete_action.js",
    "/src/cad/bindings/cad_reporter_profile_bindings.js",
    "/src/cad/bindings/cad_ticket_volunteers_bindings.js",
    "/src/cad/cad_event_bindings.js",
    "/src/cad/shell/cad_workspace_views.js",
    "/src/cad/shell/cad_workspace_controller.js",
    "/src/cad/cad_shell.js",
    "/app.js",
)


def render_dynamic_cad_shell(base_url: str = "http://127.0.0.1:8000") -> str:
    """Builds the programmatic CAD console bootstrap document without static HTML files."""
    _ = base_url
    lazy_vendor = "/assets/vendor/livekit-client.umd.min.js"
    scripts = "\n".join(
        f'    <script src="{src}?v=20261121a" defer></script>' for src in CAD_SCRIPT_ORDER if src != lazy_vendor
    )
    return (
        '<!doctype html>\n<html lang="id">\n  <head>\n'
        '    <meta charset="utf-8" />\n'
        '    <meta name="viewport" content="width=device-width, initial-scale=1" />\n'
        '    <meta name="description" content="Commensys Admin CAD console for dispatch triage, Laya telemetry, and zero-trust security audit governance." />\n'
        '    <meta name="robots" content="noindex, nofollow" />\n'
        '    <meta name="theme-color" content="#102A54" />\n'
        "    <title>Commensys Admin CAD</title>\n"
        f'    <link rel="prefetch" as="script" href="{lazy_vendor}?v=20261121a" />\n'
        '    <link rel="stylesheet" href="/tokens.css?v=20261121a" />\n'
        '    <link rel="stylesheet" href="/leaflet.css?v=20261121a" />\n'
        '    <link rel="stylesheet" href="/styles.css?v=20261121a" />\n'
        "  </head>\n"
        '  <body class="bg-white font-sans text-gray-900 antialiased overflow-x-hidden min-h-screen">\n'
        '    <main id="app-root" class="workspace bg-white min-h-screen">\n'
        '      <div id="view-admin" class="w-full h-full"></div>\n'
        "    </main>\n"
        '    <div id="toast-region" class="pointer-events-none fixed top-5 right-5 z-[9999] flex flex-col gap-2.5" role="status" aria-live="polite"></div>\n'
        f"{scripts}\n  </body>\n</html>\n"
    )


def _iter_chunks(doc: str, chunk_size: int = 2048) -> Iterator[bytes]:
    encoded = doc.encode("utf-8")
    for idx in range(0, len(encoded), chunk_size):
        yield encoded[idx : idx + chunk_size]


def _stream_html_doc(doc: str) -> StreamingResponse:
    return StreamingResponse(
        _iter_chunks(doc),
        media_type="text/html; charset=utf-8",
        headers={"Cache-Control": "no-store", "X-Commensys-Entry": "dynamic-streaming"},
    )


def stream_dynamic_cad_shell(base_url: str = "http://127.0.0.1:8000") -> StreamingResponse:
    return _stream_html_doc(render_dynamic_cad_shell(base_url=base_url))
