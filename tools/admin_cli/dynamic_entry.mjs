export const CAD_SCRIPTS = [
  "/runtime-config.js",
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
];

export function buildDynamicEntryHtml() {
  const lazyVendor = "/assets/vendor/livekit-client.umd.min.js";
  const scripts = CAD_SCRIPTS
    .filter((src) => src !== lazyVendor)
    .map((src) => `    <script src="${src}?v=20261121a" defer></script>`)
    .join("\n");
  return `<!doctype html>
<html lang="id">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <meta name="description" content="Commensys Admin CAD console for dispatch triage, Laya telemetry, and zero-trust security audit governance." />
    <meta name="robots" content="noindex, nofollow" />
    <title>Commensys Admin CAD</title>
    <link rel="icon" type="image/png" href="/assets/Logo_Gambar_crop.png" />
    <link rel="preconnect" href="https://tile.openstreetmap.org" crossorigin />
    <link rel="prefetch" as="script" href="${lazyVendor}?v=20261121a" />
    <link rel="stylesheet" href="/tokens.css?v=20261121a" />
    <link rel="stylesheet" href="/leaflet.css?v=20261121a" />
    <link rel="stylesheet" href="/styles.css?v=20261121a" />
  </head>
  <body class="bg-white font-sans text-gray-900 antialiased overflow-x-hidden min-h-screen">
    <main id="app-root" class="workspace bg-white min-h-screen">
      <div id="view-admin" class="w-full h-full"></div>
    </main>
    <div id="toast-region" class="pointer-events-none fixed top-5 right-5 z-[9999] flex flex-col gap-2.5" role="status" aria-live="polite"></div>
${scripts}
  </body>
</html>`;
}
