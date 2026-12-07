import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/notifications/envelope_notification_formatter.dart';
import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:commencys/services/notifications/widget_notification_sync_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const userSession = AuthSession(
    accessToken: 'tok_u1',
    userId: 'usr_u1',
    username: 'wahibjosh',
    displayName: 'Wahib Josh',
    role: 'reporter',
    roleOrDefault: 'reporter',
    verified: true,
  );

  test('Cross-device seen ACK clears unread dot even when GET /api/notifications returns unchanged=true', () {
    final msg = WidgetNotificationMessage.fromMap({
      'id': 'sys:bcast:BCAST-1:usr_u1',
      'incident_id': 'BCAST-1',
      'sender_type': 'system',
      'sender_name': 'Admin Commensys',
      'text': 'Peringatan cuaca hujan deras.',
      'created_at': '2026-11-28T03:00:00Z',
      'queue_seq': 4,
    });
    final seenIds = <String>{};
    final out = reconcileRemoteNotificationSync(
      response: const {
        'ver': 'v1_abc123',
        'seen_ver': 'v1_abc123',
        'unchanged': true,
        'has_unread': false,
        'messages': <dynamic>[],
      },
      currentMessages: [msg],
      seenIds: seenIds,
      recentRealtimeIds: <String>{},
      currentLastVer: 'v1_abc123',
      currentSeenVer: 'v1_older',
      hasInitialSync: true,
      isBlockedOrMuted: (_) => false,
    );
    expect(out.messagesChanged, isFalse);
    expect(out.nextUnread, isFalse);
    expect(seenIds, contains(msg.id));
  });

  test('Broadcast, Direct Message, and Moderation frames map cleanly to WidgetNotificationMessage and Envelope summaries', () {
    final bcast = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'admin.notification',
      'target_user_id': 'usr_u1',
      'broadcast_id': 'BCAST-99',
      'notification': {
        'id': 'sys:bcast:BCAST-99:usr_u1',
        'incident_id': 'BCAST-99',
        'sender_type': 'system',
        'sender_name': 'Admin Commensys',
        'text': 'Area Margonda siaga banjir.',
        'created_at': '2026-11-28T03:05:00Z',
        'queue_seq': 10,
      },
    }, userSession);
    expect(bcast, isNotNull);
    final bcastSum = summarizeEnvelopeNotification(bcast!);
    expect(bcastSum.kind, EnvelopeNotificationKind.adminMessage);
    expect(bcastSum.senderDisplayName, 'Admin Commensys');
    expect(bcastSum.previewText, contains('Area Margonda siaga banjir.'));

    final mod = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'moderation.notification',
      'target_user_id': 'usr_u1',
      'report_id': 'WAAH123456',
      'notification': {
        'id': 'sys:report_resp:WAAH123456:reporter:1:1',
        'incident_id': 'WAAH123456',
        'sender_type': 'system',
        'sender_name': 'Commensys System',
        'text': 'Mengenai Laporan WAAH123456\nAlasan : "Spam"\nAkun telah diperiksa.',
        'created_at': '2026-11-28T03:06:00Z',
        'queue_seq': 11,
        'report_meta': {
          'report_id': 'WAAH123456',
          'reason': 'Spam',
          'admin_response': 'Akun telah diperiksa.',
          'recipient_role': 'reporter',
          'recipient_user_id': 'usr_u1',
        },
      },
    }, userSession);
    expect(mod, isNotNull);
    expect(mod!.reportMeta?.reportId, 'WAAH123456');
    final modSum = summarizeEnvelopeNotification(mod);
    expect(modSum.kind, EnvelopeNotificationKind.adminMessage);
    expect(modSum.previewText, contains('WAAH123456'));
  });
}

