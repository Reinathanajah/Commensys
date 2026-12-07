import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../auth_session_service.dart';
import 'pipeline_event_merger.dart';

/// Immutable payload for in-app terminal status confirmation banners.
class InAppEventBannerPayload {
  final String incidentId, eventTitle;
  final bool isCancelled;
  final Incident? incidentSnapshot;

  const InAppEventBannerPayload({
    required this.incidentId,
    required this.eventTitle,
    required this.isCancelled,
    this.incidentSnapshot,
  });

  String get dedupKey => '${isCancelled ? 'cancelled' : 'resolved'}:$incidentId';

  String buildPlainText() => isCancelled
      ? 'Event $eventTitle telah berhasil dibatalkan'
      : 'Event $eventTitle telah selesai';
}

/// Request carrying a resolved ticket target through the 3-step Alerts spotlight sequence.
class ResolvedTicketSpotlightRequest {
  final String incidentId;
  final Incident? incidentSnapshot;
  final bool alreadyOnAlertsPage;
  final int requestId;

  const ResolvedTicketSpotlightRequest({
    required this.incidentId,
    this.incidentSnapshot,
    this.alreadyOnAlertsPage = false,
    required this.requestId,
  });
}

String _resolveEventTitle(Map<String, dynamic> frame, Incident? cached) {
  final fromFrame = (frame['title'] as String? ?? '').trim();
  if (fromFrame.isNotEmpty) return fromFrame;
  final fromCache = (cached?.title ?? '').trim();
  return fromCache.isNotEmpty ? fromCache : 'Laporan Insiden';
}

Incident _resolveSnapshot(Map<String, dynamic> frame, String id, String title, Incident? cached) {
  final normalized = <String, dynamic>{...frame, 'id': id, 'title': title, 'status': 'resolved'};
  if (cached != null) return mergePipelineEvent(cached, normalized);
  return Incident(
    id: id, title: title, description: (frame['description'] as String? ?? '').trim(),
    category: (frame['category'] as String? ?? 'other').trim(), urgency: (frame['urgency'] as String? ?? 'P3').trim(),
    status: 'resolved', latitude: 0, longitude: 0,
    createdAt: DateTime.tryParse('${frame['created_at'] ?? ''}') ?? DateTime.now(),
    reporterRef: frame['reporter_ref']?.toString(), reporterName: (frame['reporter_name'] as String? ?? '').trim(),
    locationName: (frame['location_name'] as String? ?? '').trim(), cardStripes: const ['resolved'],
  );
}

/// Builds an in-app banner payload ONLY for user-driven cancel/resolve terminal WS frames.
InAppEventBannerPayload? buildTerminalBannerPayloadFromFrame(
  Map<String, dynamic> frame, AuthSession? session, {bool isOwnIncident = false, Incident? cachedIncident}
) {
  final type = (frame['type'] as String? ?? '').trim();
  final isCancel = type == 'incident.cancelled' || type == 'incident.purged';
  final isResolve = type == 'incident.resolved';
  if ((!isCancel && !isResolve) || frame['purged_by_admin'] == true || session == null) return null;

  final uid = session.userId.trim();
  if (uid.isEmpty) return null;
  final reporterRef = frame['reporter_ref']?.toString().trim() ?? '';
  final actorRef = frame['actor_ref']?.toString().trim() ?? '';
  if (!isOwnIncident && reporterRef != uid && actorRef != uid) return null;

  final id = (frame['id'] ?? frame['incident_id'] ?? '').toString().trim();
  if (id.isEmpty) return null;
  final title = _resolveEventTitle(frame, cachedIncident);
  return InAppEventBannerPayload(
    incidentId: id, eventTitle: title, isCancelled: isCancel,
    incidentSnapshot: isCancel ? null : _resolveSnapshot(frame, id, title, cachedIncident),
  );
}

/// Renders the in-app banner row with a solid white bell icon and WCAG AA bold status keyword.
Widget buildTerminalBannerContent(InAppEventBannerPayload payload) => Row(
  children: [
    const Icon(Icons.notifications_rounded, key: Key('app_event_notification_bell'), color: Colors.white, size: 19),
    const SizedBox(width: 10),
    Expanded(
      child: Text.rich(
        key: const Key('app_event_notification_text'),
        TextSpan(
          style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500, height: 1.3),
          children: [
            TextSpan(text: 'Event ${payload.eventTitle} '),
            if (payload.isCancelled) ...[
              const TextSpan(text: 'telah berhasil '),
              const TextSpan(text: 'dibatalkan', style: TextStyle(fontFamily: 'Arial', color: Color(0xFFF87171), fontWeight: FontWeight.w800)),
            ] else ...[
              const TextSpan(text: 'telah '),
              const TextSpan(text: 'selesai', style: TextStyle(fontFamily: 'Arial', color: Color(0xFF4ADE80), fontWeight: FontWeight.w800)),
            ],
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  ],
);
