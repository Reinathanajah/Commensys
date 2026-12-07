import 'dart:async';

import 'package:commensys_dummy/screens/phone_dummy/phone_dummy_home_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/notifications/envelope_notification_formatter.dart';
import 'package:commencys/services/notifications/home_widget_platform_bridge.dart';
import 'package:commencys/services/notifications/widget_notification_controller.dart';
import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/calls/call_system_notification_banner.dart';
import 'package:commencys/widgets/home_widget/envelope_system_notification_banner.dart';
import 'package:commencys/widgets/home_widget/widget_live_elapsed_row.dart';
import 'package:commencys/widgets/home_widget/widget_notification_box_popup.dart';
import 'package:commencys/widgets/home_widget/widget_notification_rich_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../Test_Support/flutter/auth_report_fakes.dart';

class _TestCallSocket extends CoordinationSocket {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get messages => _ctrl.stream;
  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);
  @override
  void dispose() {
    _ctrl.close();
    super.dispose();
  }
}

void main() {
  tearDown(() {
    HomeWidgetPlatformBridge.debugEnvelopeNotificationSink = null;
    HomeWidgetPlatformBridge.debugEnvelopeCancelSink = null;
  });

  test('Envelope pipeline dispatches OS notification for volunteer join/leave & System/Admin while ignoring call frames', () {
    final dispatched = <({String title, String body, String category})>[];
    var cancelCount = 0;
    HomeWidgetPlatformBridge.debugEnvelopeNotificationSink = (title, body, category) async {
      dispatched.add((title: title, body: body, category: category));
    };
    HomeWidgetPlatformBridge.debugEnvelopeCancelSink = () => cancelCount++;

    const session = AuthSession(
      userId: 'usr_owner',
      username: 'wahibjosh',
      displayName: 'Wahib Josh',
      role: 'reporter',
      roleOrDefault: 'reporter',
      verified: true,
      accessToken: 'tok-owner',
    );

    // 1. Call frames must NEVER enter Widget Envelope pipeline
    expect(
      WidgetNotificationMessage.fromRealtimeFrame({
        'type': 'call.invite',
        'call_id': 'call_1',
        'incident_id': 'inc-1',
        'caller_name': 'Reinathan',
      }, session),
      isNull,
    );

    final ctrl = WidgetNotificationController();

    // 2. Volunteer masuk Event
    final joinMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.assignment_accepted',
      'id': 'inc-join-1',
      'status': 'accepted',
      'title': 'Dahan Pohon Menjuntai',
      'reporter_ref': 'usr_owner',
      'accepted_by': 'usr_vol_1',
      'responder_name': 'Reinathan Ezkhiel',
      'updated_at': '2026-11-24T01:00:00Z',
    }, session)!;
    ctrl.ingestMessage(joinMsg);
    expect(dispatched.length, 1);
    expect(dispatched.last.title, kEnvelopeNotificationTitle);
    expect(dispatched.last.category, 'Relawan Masuk Event');
    expect(dispatched.last.body, contains('Reinathan Ezkhiel'));

    // 3. Volunteer keluar Event
    final leaveMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.assignment_abandoned',
      'id': 'inc-join-1',
      'status': 'broadcast',
      'title': 'Dahan Pohon Menjuntai',
      'reporter_ref': 'usr_owner',
      'abandoned_by': 'usr_vol_1',
      'abandoned_name': 'Reinathan Ezkhiel',
      'abandoned_note': 'Ban bocor di jalan',
      'updated_at': '2026-11-24T01:05:00Z',
    }, session)!;
    ctrl.ingestMessage(leaveMsg);
    expect(dispatched.length, 2);
    expect(dispatched.last.title, kEnvelopeNotificationTitle);
    expect(dispatched.last.category, 'Relawan Keluar Event');
    expect(dispatched.last.body, contains('Ban bocor di jalan'));

    // 4. Admin / Commensys System message
    final adminMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'admin.notification',
      'id': 'sys:admin_push:1',
      'target_user_id': 'usr_owner',
      'text': 'Pemeliharaan kanal koordinasi selesai. Semua layanan aktif.',
      'created_at': '2026-11-24T01:10:00Z',
    }, session)!;
    ctrl.ingestMessage(adminMsg);
    expect(dispatched.length, 3);
    expect(dispatched.last.title, kEnvelopeNotificationTitle);
    expect(dispatched.last.category, 'Commensys System');
    expect(dispatched.last.body, contains('Pemeliharaan kanal koordinasi selesai'));

    // 5. Moderation admin message
    final modMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'moderation.notification',
      'target_user_id': 'usr_owner',
      'notification': {
        'id': 'sys:report_resp:R1:reported:1',
        'incident_id': 'R1',
        'sender_type': 'system',
        'sender_id': 'system:commensys',
        'sender_name': 'Commensys System',
        'created_at': '2026-11-24T01:12:00Z',
        'text': 'Mengenai Laporan R1',
        'report_meta': {
          'report_id': 'R1',
          'reason': 'Verifikasi lokasi',
          'admin_response': 'Laporan diverifikasi oleh Admin CAD.',
        },
      },
    }, session)!;
    ctrl.ingestMessage(modMsg);
    expect(dispatched.length, 4);
    expect(dispatched.last.title, kEnvelopeNotificationTitle);
    expect(dispatched.last.category, 'Admin Commensys');
    expect(dispatched.last.body, contains('Laporan diverifikasi oleh Admin CAD.'));

    // 6. Laya AI triage, responder arrival, & event update all feed the OS notification tray
    final aiMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.ai_updated',
      'id': 'inc-join-1',
      'title': 'Dahan Pohon Menjuntai',
      'reporter_ref': 'usr_owner',
      'urgency': 'P1',
      'updated_at': '2026-11-24T01:13:00Z',
    }, session)!;
    ctrl.ingestMessage(aiMsg);
    expect(dispatched.length, 5);
    expect(dispatched.last.body, contains('Laya AI menyelesaikan triase'));

    // Responder arrival must NOT enter Envelope inbox (dispatched strictly as Out-of-App OS notification)
    final arrivedMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.responder_arrived',
      'id': 'inc-join-1',
      'title': 'Dahan Pohon Menjuntai',
      'reporter_ref': 'usr_owner',
      'volunteer_name': 'Reinathan Ezkhiel',
      'updated_at': '2026-11-24T01:14:00Z',
    }, session);
    expect(arrivedMsg, isNull);
    expect(dispatched.length, 5);
    expect(ctrl.osTrayMessages.length, 5);

    // Clear tray works independently, and opening Envelope clears everything
    ctrl.clearOsTray();
    expect(ctrl.osTrayMessages, isEmpty);
    expect(ctrl.activeBannerMessage, isNull);
    expect(cancelCount, 1);

    ctrl.markNotificationsSeen();
    expect(ctrl.activeBannerMessage, isNull);
    expect(ctrl.hasUnreadDot, isFalse);
    expect(cancelCount, 2);

    ctrl.dispose();
  });

  testWidgets('PhoneDummyHomeScreen displays distinct Envelope notification bar with Commensys logo and yields to incoming Call banner', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = <String, dynamic>{};
    final api = buildStatefulFakeApi(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
    final notifCtrl = WidgetNotificationController();
    final socket = _TestCallSocket();
    final calls = CallSignalingController(api: api, authSession: auth);
    calls.attachRealtime(socket: socket, enablePolling: false);

    await tester.pumpWidget(
      MaterialApp(
        home: PhoneDummyHomeScreen(
          api: api,
          authSession: auth,
          socket: socket,
          notificationController: notifCtrl,
          calls: calls,
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(EnvelopeSystemNotificationBanner), findsNothing);

    // Trigger live volunteer-joined Envelope notification
    notifCtrl.ingestMessage(
      WidgetNotificationMessage.fromMap({
        'id': 'usr:accept:EV100:usr_rei:1',
        'incident_id': 'EV100',
        'sender_type': 'user',
        'sender_id': 'usr_rei',
        'sender_name': 'Reinathan Ezkhiel',
        'text': 'Reinathan Ezkhiel telah menerima penawaran Event Dahan Pohon Menjuntai',
        'created_at': '2026-11-24T01:20:00Z',
        'user_meta': {
          'kind': 'volunteer_accepted',
          'actor_name': 'Reinathan Ezkhiel',
          'event_title': 'Dahan Pohon Menjuntai',
        },
      }),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    expect(find.byKey(const Key('envelope_os_notification_banner')), findsOneWidget);
    expect(find.byKey(const Key('envelope_os_notif_logo')), findsOneWidget);
    expect(find.byKey(const Key('envelope_os_notif_shield_logo')), findsOneWidget);
    expect(find.byKey(const Key('envelope_os_notif_sender_avatar')), findsOneWidget);
    final envSurface = tester.widget<Container>(find.byKey(const Key('envelope_os_notif_surface')));
    final envDeco = envSurface.decoration! as BoxDecoration;
    expect(envDeco.border, isNull);
    expect(envDeco.color!.a, lessThan(1.0));
    final envTitleText = tester.widget<Text>(find.byKey(const Key('envelope_os_notif_title'))).textSpan!.toPlainText();
    expect(envTitleText, 'Pesan baru dari Reinathan Ezkhiel pada Envelope');
    expect(find.text('Envelope'), findsNothing);
    expect(find.text('Relawan Masuk Event'), findsNothing);
    expect(find.textContaining('•'), findsNothing);
    // Strictly distinct from Call notification: zero Tolak/Terima buttons
    expect(find.byKey(const Key('call_os_notif_accept_btn')), findsNothing);
    expect(find.byKey(const Key('call_os_notif_decline_btn')), findsNothing);
    expect(find.byType(CallSystemNotificationBanner), findsNothing);

    // Incoming Call takes top priority over Envelope banner (no overlap)
    socket.emit({
      'type': 'call.signal',
      'packet': {
        'signal_type': 'offer',
        'call_id': 'call_sep_1',
        'event_id': 'EV100',
        'event_title': 'Dahan Pohon Menjuntai',
        'media_type': 'voice',
        'from_user_id': 'usr_rei',
        'caller_name': 'Reinathan Ezkhiel',
        'to_user_id': auth.currentSession!.userId,
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}},
        'created_at_ms': DateTime.now().millisecondsSinceEpoch,
      },
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.byType(CallSystemNotificationBanner), findsOneWidget);
    expect(find.byType(EnvelopeSystemNotificationBanner), findsNothing);

    // Ending call restores Envelope banner until opened
    await calls.endOrRejectCall();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.byType(EnvelopeSystemNotificationBanner), findsOneWidget);

    // Tapping Mobile OS Status Bar pulls down Notification Shade listing the live tray
    await tester.tap(find.byKey(const Key('phone_dummy_status_bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone_dummy_notification_shade')), findsOneWidget);
    expect(find.text('Bilah Notifikasi'), findsOneWidget);
    expect(find.text('COMMENSYS ENVELOPE (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('phone_dummy_shade_close_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone_dummy_notification_shade')), findsNothing);

    // Tapping Envelope banner opens WidgetNotificationBoxDialog and clears banner
    await tester.tap(find.byKey(const Key('envelope_os_notif_open_tap')));
    await tester.pumpAndSettle();
    expect(find.byType(WidgetNotificationBoxDialog), findsOneWidget);
    expect(notifCtrl.activeBannerMessage, isNull);
    expect(notifCtrl.osTrayMessages, isEmpty);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    calls.dispose();
    socket.dispose();
    notifCtrl.dispose();
    auth.dispose();
    api.dispose();
  });

  testWidgets('EnvelopeSystemNotificationBanner ticks live relative counter (Baru saja -> 59 dtk -> 1m), normalizes plain text, and uses solo shield for Commensys System', (tester) async {
    final baseTime = DateTime.utc(2026, 11, 24, 4, 0, 0);
    var fakeNow = baseTime;

    final sysMsg = WidgetNotificationMessage.fromMap({
      'id': 'sys:norm:1',
      'incident_id': 'EV200',
      'sender_type': 'system',
      'sender_id': 'system:commensys',
      'sender_name': 'Commensys System',
      'text': '**Perhatian** — Jadwal *evakuasi*\nberubah menjadi aman.',
      'created_at': baseTime.toIso8601String(),
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EnvelopeSystemNotificationBanner(
            message: sysMsg,
            onOpenEnvelope: () {},
            nowProvider: () => fakeNow,
            tickInTests: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('envelope_os_notif_shield_logo')), findsOneWidget);
    expect(find.byKey(const Key('envelope_os_notif_sender_avatar')), findsNothing);
    expect(find.text('Baru saja'), findsOneWidget);
    expect(find.text('Perhatian, Jadwal evakuasi berubah menjadi aman.'), findsOneWidget);
    final titleText = tester.widget<Text>(find.byKey(const Key('envelope_os_notif_title'))).textSpan!.toPlainText();
    expect(titleText, 'Pesan baru dari Commensys System pada Envelope');

    fakeNow = baseTime.add(const Duration(seconds: 59));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('59 dtk yang lalu'), findsOneWidget);

    fakeNow = baseTime.add(const Duration(seconds: 60));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1m yang lalu'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Envelope Elapsed Time counts up live for active events and freezes for finished/cancelled events', (tester) async {
    final start = DateTime.utc(2026, 11, 24, 4, 0, 0);
    var fakeNow = start;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              WidgetLiveElapsedRow(
                key: const Key('elapsed_active_row'),
                publishedAtIso: start.subtract(const Duration(seconds: 16)).toIso8601String(),
                fallbackSeconds: 16,
                fallbackText: '16 dtk',
                status: 'broadcast',
                nowProvider: () => fakeNow,
                tickInTests: true,
              ),
              WidgetLiveElapsedRow(
                key: const Key('elapsed_finished_row'),
                publishedAtIso: start.subtract(const Duration(seconds: 16)).toIso8601String(),
                fallbackSeconds: 16,
                fallbackText: '16 dtk',
                status: 'resolved',
                nowProvider: () => fakeNow,
                tickInTests: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Elapsed Time : 16 dtk', findRichText: true), findsNWidgets(2));

    fakeNow = start.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));

    final activeText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('elapsed_active_row')), matching: find.byType(Text))).textSpan!.toPlainText();
    final finishedText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('elapsed_finished_row')), matching: find.byType(Text))).textSpan!.toPlainText();
    expect(activeText, 'Elapsed Time : 19 dtk');
    expect(finishedText, 'Elapsed Time : 16 dtk');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Plain-text Elapsed lines tick live for unfinished events and freeze when eventFinished or admin current_status is terminal', (tester) async {
    final start = DateTime.utc(2026, 11, 24, 5, 0, 0);
    var fakeNow = start;

    final plainActive = WidgetNotificationMessage.fromMap({
      'id': 'sys:custom:EV77',
      'incident_id': 'EV77',
      'sender_type': 'system',
      'sender_id': 'system:commensys',
      'sender_name': 'Commensys System',
      'text': 'Pantauan Lapangan\nElapsed : 01:05\nStatus : Broadcasting',
      'created_at': start.toIso8601String(),
      'timestamp_local': '12:00',
    });
    final adminResolvedLater = WidgetNotificationMessage.fromMap({
      'id': 'sys:admin_triage_updated:EV78:1',
      'incident_id': 'EV78',
      'sender_type': 'system',
      'sender_id': 'system:commensys',
      'sender_name': 'Commensys System',
      'text': 'Triase diperbarui',
      'created_at': start.toIso8601String(),
      'timestamp_local': '12:00',
      'admin_meta': {
        'kind': 'admin_triage_updated',
        'event_title': 'Pohon Tumbang',
        'new_value': 'P1',
        'previous_status': 'broadcast',
        'current_status': 'resolved',
        'published_at': start.subtract(const Duration(seconds: 40)).toIso8601String(),
        'published_no_wib': '24 Nov 2026, 11:59',
        'elapsed_seconds': 40,
        'elapsed_text': '40 dtk',
        'reason': 'Eskalasi prioritas',
      },
    });
    final threadFinished = collectTerminalIncidentIds([
      plainActive,
      WidgetNotificationMessage.fromMap({
        'id': 'sys:own:EV79:resolved',
        'incident_id': 'EV79',
        'sender_type': 'system',
        'sender_id': 'system:commensys',
        'sender_name': 'Commensys System',
        'text': 'Laporan Anda (Genangan) telah diselesaikan.',
        'created_at': start.toIso8601String(),
        'timestamp_local': '12:00',
      }),
    ]);
    expect(threadFinished.contains('EV79'), isTrue);
    expect(threadFinished.contains('EV77'), isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              WidgetNotificationRichBody(
                message: plainActive,
                nowProvider: () => fakeNow,
                tickInTests: true,
              ),
              WidgetNotificationRichBody(
                message: adminResolvedLater,
                nowProvider: () => fakeNow,
                tickInTests: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    fakeNow = start.add(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));

    final plainElapsed = tester.widget<Text>(
      find.descendant(of: find.byKey(const Key('widget_plain_elapsed_sys:custom:EV77_0')), matching: find.byType(Text)),
    ).textSpan!.toPlainText();
    final adminElapsed = tester.widget<Text>(
      find.descendant(of: find.byKey(const Key('widget_admin_elapsed_admin_triage_updated_EV78')), matching: find.byType(Text)),
    ).textSpan!.toPlainText();
    expect(plainElapsed, 'Elapsed : 1 mnt 9 dtk');
    expect(adminElapsed, 'Elapsed Time : 40 dtk');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('PhoneDummyHomeScreen emulator switches cleanly between Lock Screen (with live Call & Envelope notifications), Home Screen, and embedded Commensys App', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = <String, dynamic>{};
    final api = buildStatefulFakeApi(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
    final notifCtrl = WidgetNotificationController();
    final socket = _TestCallSocket();
    final calls = CallSignalingController(api: api, authSession: auth);
    calls.attachRealtime(socket: socket, enablePolling: false);

    notifCtrl.ingestMessage(
      WidgetNotificationMessage.fromMap({
        'id': 'sys:lock:1',
        'incident_id': 'EV900',
        'sender_type': 'system',
        'sender_id': 'system:commensys',
        'sender_name': 'Commensys System',
        'text': 'Laporan baru aktif di sekitar Anda.',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PhoneDummyHomeScreen(
          api: api,
          authSession: auth,
          socket: socket,
          notificationController: notifCtrl,
          calls: calls,
        ),
      ),
    );
    await tester.pump();

    // 1. Lock phone via status bar -> Lock Screen displays live Notification Shade stack
    await tester.tap(find.byKey(const Key('phone_dummy_lock_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone_dummy_lock_screen')), findsOneWidget);
    expect(find.byKey(const Key('phone_dummy_lock_notifications')), findsOneWidget);
    expect(find.byType(EnvelopeSystemNotificationBanner), findsOneWidget);

    // 2. Unlock phone -> back to Home Screen
    await tester.tap(find.byKey(const Key('phone_dummy_unlock_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone_dummy_lock_screen')), findsNothing);
    expect(find.byKey(const Key('phone_dummy_apps_grid')), findsOneWidget);

    // 3. Open Commensys inside emulator -> shows embedded App + Home Gesture Bar -> return to Home
    await tester.tap(find.byKey(const Key('phone_dummy_open_commensys_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('phone_dummy_embedded_app_surface')), findsOneWidget);
    expect(find.byKey(const Key('phone_dummy_home_gesture_bar')), findsOneWidget);

    await tester.tap(find.byKey(const Key('phone_dummy_home_gesture_bar')));
    await tester.pump();
    expect(find.byKey(const Key('phone_dummy_apps_grid')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    calls.dispose();
    socket.dispose();
    notifCtrl.dispose();
    auth.dispose();
    api.dispose();
  });
}
