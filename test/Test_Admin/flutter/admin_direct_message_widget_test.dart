import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/notifications/widget_notification_controller.dart';
import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Admin Direct Message admin.notification WS frame delivers strictly to target user widget with unread dot and banner', () {
    const targetSession = AuthSession(
      accessToken: 'tok_target',
      userId: 'usr_target_1',
      username: 'ahmad_vol',
      displayName: 'Ahmad Relawan',
      role: 'volunteer',
      roleOrDefault: 'volunteer',
      verified: true,
    );
    const otherSession = AuthSession(
      accessToken: 'tok_other',
      userId: 'usr_other_2',
      username: 'bima_vol',
      displayName: 'Bima Pratama',
      role: 'volunteer',
      roleOrDefault: 'volunteer',
      verified: true,
    );

    final dmFrame = <String, dynamic>{
      'type': 'admin.notification',
      'target_user_id': 'usr_target_1',
      'direct_message_id': 'DM-2026-001',
      'notification': <String, dynamic>{
        'id': 'sys:dm:DM-2026-001:usr_target_1',
        'incident_id': 'DM-2026-001',
        'sender_type': 'system',
        'sender_id': 'system:commensys',
        'sender_name': 'Admin Commensys',
        'sender_avatar_asset': kCommensysSystemAvatarAsset,
        'text': 'Mohon menuju posko utara sekarang.',
        'created_at': '2026-11-28T02:30:00Z',
        'timestamp_local': '09:30',
        'tz_offset_minutes': 420,
        'queue_seq': 7,
      },
    };

    final forTarget = WidgetNotificationMessage.fromRealtimeFrame(dmFrame, targetSession);
    final forOther = WidgetNotificationMessage.fromRealtimeFrame(dmFrame, otherSession);
    expect(forOther, isNull);
    expect(forTarget, isNotNull);
    expect(forTarget!.senderType, WidgetNotificationSenderType.system);
    expect(forTarget.senderName, 'Admin Commensys');
    expect(forTarget.text, 'Mohon menuju posko utara sekarang.');

    final ctrl = WidgetNotificationController();
    addTearDown(ctrl.dispose);
    ctrl.ingestMessage(forTarget);
    expect(ctrl.hasUnreadDot, isTrue);
    expect(ctrl.activeBannerMessage?.id, forTarget.id);
    expect(ctrl.messages.first.text, 'Mohon menuju posko utara sekarang.');
  });
}
