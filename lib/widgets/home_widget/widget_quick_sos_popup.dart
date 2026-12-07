import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../services/live_location_controller.dart';
import '../../services/notifications/widget_notification_controller.dart';
import '../../services/notifications/widget_notification_models.dart';
import '../../services/reporter_coherence_controller.dart';
import '../sos/home/inform_event/inform_event_buffer_dialog.dart';

/// Opens the existing Inform an Event (Quick SOS P1) form container directly on the Mobile Home Page without opening the App.
Future<Incident?> openWidgetQuickSosPopup(
  BuildContext context, {
  ApiClient? api,
  AuthSessionService? authSession,
  LiveLocationController? liveLocation,
  ReporterCoherenceController? coherence,
  WidgetNotificationController? notificationController,
}) async {
  final ownsApi = api == null;
  final effectiveApi = api ?? ApiClient();
  try {
    final created = await openInformEventBufferDialog(
      context,
      api: effectiveApi,
      authSession: authSession,
      liveLocation: liveLocation,
      coherence: coherence,
      initialEmergencySos: true,
      initialCategory: 'Lainnya',
      initialTitle: 'Darurat Cepat (SOS)',
      initialStep: 1,
    );
    if (created != null && notificationController != null) {
      notificationController.ingestMessage(
        WidgetNotificationMessage(
          id: 'sys_sos_sent_${created.id}',
          incidentId: created.id,
          senderType: WidgetNotificationSenderType.system,
          senderId: 'system:commensys',
          senderName: 'Commensys System',
          senderAvatarAsset: kCommensysSystemAvatarAsset,
          senderAvatarColor: '#10326E',
          text: 'Sistem menyiarkan laporan Anda (${created.title}) ke komunitas sekitar.',
          createdAt: created.createdAt,
          timestampLabel: WidgetNotificationMessage.formatLocalTime(created.createdAt),
        ),
        triggerUnreadDot: true,
      );
    }
    return created;
  } finally {
    if (ownsApi) effectiveApi.dispose();
  }
}
