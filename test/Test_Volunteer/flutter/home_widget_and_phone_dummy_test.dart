import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commensys_dummy/screens/phone_dummy/phone_dummy_home_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/pipeline_event_merger.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/notifications/widget_notification_controller.dart';
import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:commencys/services/notifications/widget_notification_thread_grouping.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/auth/widgets/commensys_canvas_backdrop.dart';
import 'package:commencys/widgets/home_widget/commensys_pinched_widget.dart';
import 'package:commencys/widgets/home_widget/widget_notification_box_popup.dart';
import 'package:commencys/widgets/home_widget/widget_notification_day_pill.dart';
import 'package:commencys/widgets/home_widget/widget_notification_rich_body.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_buffer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../../Test_Support/flutter/auth_report_fakes.dart';

void main() {
  testWidgets(
    'Page HP Dummy hosts top-left pinched widget with left Envelope+RedDot one-way pale-blue chatbox and right Quick SOS popup without opening main app',
    (tester) async {
      for (final size in const [Size(360, 740), Size(768, 1024), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final state = <String, dynamic>{};
        final api = buildStatefulFakeApi(state);
        final auth = AuthSessionService(api: api, inMemoryOnly: true);
        await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
        final loc = FakeLocationService();
        final liveLoc = LiveLocationController(
          locationService: loc, api: api, authSession: auth, enablePositionStream: false,
        );
        await liveLoc.setManualPoint(const LatLng(-6.3688, 106.8299));

        final notifCtrl = WidgetNotificationController(
          initialMessages: [
            WidgetNotificationMessage(
              id: 'sys:own:inc-1:broadcast', incidentId: 'inc-1',
              senderType: WidgetNotificationSenderType.system,
              senderId: 'system:commensys', senderName: 'Commensys System',
              senderAvatarAsset: kCommensysSystemAvatarAsset,
              text: 'Sistem menyiarkan laporan Anda ke komunitas sekitar.',
              createdAt: DateTime.utc(2026, 11, 20, 6, 15), timestampLabel: '13:15', tzOffsetMinutes: 420,
            ),
            WidgetNotificationMessage(
              id: 'usr:resp:inc-2:usr_vol_ahmad', incidentId: 'inc-2',
              senderType: WidgetNotificationSenderType.user,
              senderId: 'usr_vol_ahmad', senderName: 'Ahmad Relawan', senderAvatarColor: '#0F766E',
              text: 'Ahmad Relawan merespons laporan Anda: Darurat Gerbang UI',
              createdAt: DateTime.utc(2026, 11, 20, 6, 18), timestampLabel: '13:18', tzOffsetMinutes: 420,
            ),
          ],
          initialHasUnreadDot: true,
        );

        var openedMainApp = false;
        await tester.pumpWidget(
          MaterialApp(
            home: PhoneDummyHomeScreen(
              api: api, authSession: auth, liveLocation: liveLoc,
              notificationController: notifCtrl, onOpenCommensysApp: () => openedMainApp = true,
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('commensys_pinched_widget')), findsOneWidget);
        expect(find.byType(CommensysPinchedWidget), findsOneWidget);
        expect(find.byKey(const Key('phone_dummy_apps_grid')), findsOneWidget);
        expect(find.byKey(const Key('phone_dummy_account_pill')), findsNothing);
        expect(find.byKey(const Key('phone_dummy_connect_account_cta')), findsNothing);
        expect(find.text('Login HP'), findsNothing);
        expect(find.textContaining('Hubungkan akun Commensys'), findsNothing);

        final leftCircle = find.byKey(const Key('widget_notification_circle_btn'));
        final rightCircle = find.byKey(const Key('widget_quick_sos_circle_btn'));
        expect(tester.getRect(leftCircle).size, const Size(48, 48));
        expect(tester.getRect(rightCircle).size, const Size(48, 48));
        expect(tester.getCenter(leftCircle).dx, lessThan(tester.getCenter(rightCircle).dx));
        expect(find.byKey(const Key('widget_envelope_red_dot')), findsOneWidget);
        expect(find.byIcon(Icons.mail_rounded), findsOneWidget);
        expect(find.byIcon(Icons.sensors_rounded), findsOneWidget);

        await tester.tap(leftCircle);
        await tester.pumpAndSettle();

        expect(openedMainApp, isFalse);
        expect(find.byType(WidgetNotificationBoxDialog), findsOneWidget);
        final box = tester.widget<Container>(find.byKey(const Key('widget_notification_container_box')));
        expect((box.decoration! as BoxDecoration).gradient, AppTokens.brandCanvasGradient);
        expect(find.descendant(of: find.byType(WidgetNotificationBoxDialog), matching: find.byType(CommensysCanvasBackdrop)), findsOneWidget);
        expect(find.byKey(const Key('widget_notification_refresh_btn')), findsNothing);
        expect(find.byIcon(Icons.refresh_rounded), findsNothing);
        expect(find.descendant(of: find.byKey(const Key('widget_notification_container_box')), matching: find.byType(Divider)), findsNothing);

        final sysBubble = tester.widget<Container>(find.byKey(const Key('widget_chatbox_sys:own:inc-1:broadcast')));
        final sysDec = sysBubble.decoration! as BoxDecoration;
        expect(sysDec.color, const Color(0xFFDBEAFE));
        expect(sysDec.border, isNull);
        expect(find.byKey(const Key('widget_chat_system_avatar_sys:own:inc-1:broadcast')), findsOneWidget);
        expect(find.byKey(const Key('widget_chat_user_avatar_usr:resp:inc-2:usr_vol_ahmad')), findsOneWidget);
        expect(find.text('13:15'), findsOneWidget);
        expect(find.text('13:18'), findsOneWidget);
        expect(find.textContaining('WIB'), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(find.byIcon(Icons.done_all_rounded), findsNothing);

        await tester.tap(find.byKey(const Key('widget_notification_close_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('widget_envelope_red_dot')), findsNothing);

        notifCtrl.ingestMessage(
          WidgetNotificationMessage(
            id: 'usr:bcast:inc-3', incidentId: 'inc-3',
            senderType: WidgetNotificationSenderType.user,
            senderId: 'usr_budi', senderName: 'Budi Warga',
            text: 'Budi Warga menyiarkan laporan [MEDIS]: Butuh P3K',
            createdAt: DateTime.utc(2026, 11, 20, 6, 22), timestampLabel: '13:22', tzOffsetMinutes: 420,
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('widget_envelope_red_dot')), findsOneWidget);

        await tester.tap(rightCircle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(openedMainApp, isFalse);
        expect(find.byType(InformEventBufferDialog), findsOneWidget);
        expect(find.byKey(const ValueKey('inform_event_step_1')), findsOneWidget);

        await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final payload = state['lastPayload'] as Map<String, dynamic>;
        expect(payload['channel'], 'sos');
        expect(payload['quick_sos'], isTrue);
        expect(payload['severity'], 'critical');
        expect(openedMainApp, isFalse);

        await tester.tap(find.byKey(const Key('phone_dummy_open_commensys_btn')));
        await tester.pump();
        expect(openedMainApp, isTrue);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        notifCtrl.dispose();
        liveLoc.dispose();
        auth.dispose();
        api.dispose();
      }
    },
  );

  test('WidgetNotificationController aligns WS frames, persistent seen ACK, and O(1) watermark updates', () async {
    var seenAckedVer = '';
    final mockClient = MockClient((req) async {
      if (req.url.path == '/api/notifications/seen') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        seenAckedVer = '${body['ver'] ?? ''}';
        return http.Response(jsonEncode({'ok': true, 'seen_ver': seenAckedVer, 'has_unread': false}), 200);
      }
      if (req.url.path == '/api/notifications') {
        final sinceVer = req.url.queryParameters['since_ver'];
        if (sinceVer == 'v1_abc123' && seenAckedVer == 'v1_abc123') {
          return http.Response(jsonEncode({'ver': 'v1_abc123', 'seen_ver': 'v1_abc123', 'unchanged': true, 'has_unread': false, 'messages': []}), 200);
        }
        return http.Response(
          jsonEncode({
            'ver': 'v1_abc123',
            'seen_ver': seenAckedVer,
            'unchanged': false,
            'has_unread': seenAckedVer != 'v1_abc123',
            'messages': [
              {
                'id': 'sys:own:inc-9:broadcast',
                'incident_id': 'inc-9',
                'sender_type': 'system',
                'sender_id': 'system:commensys',
                'sender_name': 'Commensys System',
                'sender_avatar_asset': kCommensysSystemAvatarAsset,
                'text': 'Sistem menyiarkan laporan Anda.',
                'created_at': '2026-11-20T06:00:00Z',
                'timestamp_wib': '13:00 WIB',
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final api = ApiClient(baseUrl: 'http://localhost:8000', client: mockClient);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    const session = AuthSession(
      userId: 'usr_1', username: 'wahibjosh', displayName: 'Wahib Josh',
      role: 'reporter', roleOrDefault: 'reporter', verified: true, accessToken: 'tok-1',
    );
    auth.sessionNotifier.value = session;

    final acceptMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.assignment_accepted', 'id': 'inc-42', 'status': 'accepted',
      'title': 'Kebakaran Kecil', 'reporter_ref': 'usr_1', 'accepted_by': 'usr_vol_ahmad',
      'responder_name': 'Ahmad Relawan', 'responder_avatar_color': '#0F766E',
      'updated_at': '2026-11-20T06:30:00Z',
    }, session);
    expect(acceptMsg, isNotNull);
    expect(acceptMsg!.id, 'usr:accept:inc-42:usr_vol_ahmad:1');
    expect(acceptMsg.senderType, WidgetNotificationSenderType.user);
    expect(acceptMsg.senderAvatarColor, '#0F766E');
    expect(acceptMsg.userMeta?.kind, 'volunteer_accepted');
    expect(acceptMsg.text, 'Ahmad Relawan telah menerima penawaran Event Kebakaran Kecil');

    // Third-party reporter acceptance must not generate peer notification for unrelated user
    final unrelated = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.assignment_accepted', 'id': 'inc-43', 'status': 'accepted',
      'title': 'Incident Lain', 'reporter_ref': 'usr_other', 'accepted_by': 'usr_vol_ahmad',
    }, session);
    expect(unrelated, isNull);

    final ctrl = WidgetNotificationController(api: api, authSession: auth);
    await ctrl.syncFromBackend();
    expect(ctrl.watermarkVersion, 'v1_abc123');
    expect(ctrl.messages.length, 1);
    expect(ctrl.messages.first.timestampLabel, '13:00');
    expect(ctrl.hasUnreadDot, isTrue);

    ctrl.markNotificationsSeen();
    await Future<void>.delayed(Duration.zero);
    expect(seenAckedVer, 'v1_abc123');
    expect(ctrl.hasUnreadDot, isFalse);

    // Simulate race: HTTP poll in-flight while live WS accept arrives -> unread dot stays true!
    final racingClient = MockClient((req) async {
      if (req.url.path == '/api/notifications') {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        return http.Response(jsonEncode({'ver': 'v1_abc123', 'seen_ver': 'v1_abc123', 'unchanged': false, 'has_unread': false, 'messages': [
          {'id': 'sys:own:inc-9:broadcast', 'incident_id': 'inc-9', 'sender_type': 'system', 'sender_id': 'system:commensys', 'sender_name': 'Commensys System', 'text': 'Sistem menyiarkan laporan Anda.', 'created_at': '2026-11-20T06:00:00Z'},
        ]}), 200);
      }
      return http.Response('{}', 200);
    });
    final racingCtrl = WidgetNotificationController(
      api: ApiClient(baseUrl: 'http://localhost:8000', client: racingClient), authSession: auth,
    );
    await racingCtrl.syncFromBackend();
    racingCtrl.markNotificationsSeen();
    final inFlight = racingCtrl.syncFromBackend(silent: true);
    racingCtrl.ingestMessage(acceptMsg);
    await inFlight;
    expect(racingCtrl.hasUnreadDot, isTrue);
    expect(racingCtrl.messages.any((m) => m.id == acceptMsg.id), isTrue);
    racingCtrl.dispose();

    // Volunteer cancel (PEMBATALAN volunteer) WS template parses cleanly
    final abandonMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.assignment_abandoned', 'id': 'inc-42', 'status': 'broadcast',
      'title': 'Kebakaran Kecil', 'reporter_ref': 'usr_1', 'abandoned_by': 'usr_vol_ahmad',
      'abandoned_name': 'Ahmad Relawan', 'abandoned_note': 'Kendala armada',
      'updated_at': '2026-11-20T06:40:00Z',
    }, session);
    expect(abandonMsg, isNotNull);
    expect(abandonMsg!.senderType, WidgetNotificationSenderType.user);
    expect(abandonMsg.userMeta?.kind, 'volunteer_abandoned');
    expect(abandonMsg.text, contains('Ahmad Relawan telah membatalkan Event Kebakaran Kecil'));
    expect(abandonMsg.text, contains('Kendala armada'));

    ctrl.dispose();
    auth.dispose();
    api.dispose();
  });

  testWidgets('Admin built-in templates (Purge, Status Adjust, Triage Adjust) render pure black body, bold keys, no WIB in Waktu Terbit, and App status/triage colors', (tester) async {
    final purgeMsg = WidgetNotificationMessage.fromMap({
      'id': 'sys:admin_event_purged:DM01:1', 'incident_id': 'DM01', 'sender_type': 'system',
      'sender_id': 'system:commensys', 'sender_name': 'Commensys System',
      'sender_avatar_asset': kCommensysSystemAvatarAsset, 'text': 'Sistem membatalkan Event anda :',
      'created_at': '2026-11-20T07:10:00Z', 'timestamp_wib': '14:10 WIB',
      'admin_meta': {
        'kind': 'admin_event_purged', 'event_title': 'Kabel Putus Margonda',
        'new_value': 'cancelled', 'previous_status': 'broadcast',
        'published_at': '2026-11-20T06:45:00Z', 'published_no_wib': '20 Nov 2026, 13:45',
        'elapsed_seconds': 1500, 'elapsed_text': '25 mnt', 'reason': 'Duplikasi laporan area selatan.',
      },
    });
    final statusMsg = WidgetNotificationMessage.fromMap({
      'id': 'sys:admin_status_adjusted:DM02:1', 'incident_id': 'DM02', 'sender_type': 'system',
      'sender_id': 'system:commensys', 'sender_name': 'Commensys System',
      'sender_avatar_asset': kCommensysSystemAvatarAsset, 'text': 'Sistem telah mengubah Event anda...',
      'created_at': '2026-11-20T07:15:00Z', 'timestamp_wib': '14:15 WIB',
      'admin_meta': {
        'kind': 'admin_status_adjusted', 'event_title': 'PJU Padam UI',
        'new_value': 'broadcast', 'previous_status': 'acknowledged',
        'published_at': '2026-11-20T06:50:00Z', 'published_no_wib': '20 Nov 2026, 13:50',
        'elapsed_seconds': 1500, 'elapsed_text': '25 mnt', 'reason': 'Siap disiarkan ke komunitas.',
      },
    });
    final triageMsg = WidgetNotificationMessage.fromMap({
      'id': 'sys:admin_triage_updated:DM03:1', 'incident_id': 'DM03', 'sender_type': 'system',
      'sender_id': 'system:commensys', 'sender_name': 'Commensys System',
      'sender_avatar_asset': kCommensysSystemAvatarAsset, 'text': 'Sistem telah mengubah Triase Event anda...',
      'created_at': '2026-11-20T07:20:00Z', 'timestamp_wib': '14:20 WIB',
      'admin_meta': {
        'kind': 'admin_triage_updated', 'event_title': 'Pipa Gardu Bocor',
        'new_value': 'P1', 'previous_status': 'broadcast',
        'published_at': '2026-11-20T06:55:00Z', 'published_no_wib': '20 Nov 2026, 13:55',
        'elapsed_seconds': 1500, 'elapsed_text': '25 mnt', 'reason': 'Mendekati panel tegangan.',
      },
    });

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ctrl = WidgetNotificationController(initialMessages: [purgeMsg, statusMsg, triageMsg]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WidgetNotificationBoxDialog(controller: ctrl))));
    await tester.pumpAndSettle();

    expect(find.byType(WidgetNotificationRichBody), findsNWidgets(3));
    expect(find.byKey(const Key('widget_admin_template_admin_event_purged_DM01')), findsOneWidget);
    expect(find.byKey(const Key('widget_admin_template_admin_status_adjusted_DM02')), findsOneWidget);
    expect(find.byKey(const Key('widget_admin_template_admin_triage_updated_DM03')), findsOneWidget);

    final richTexts = tester.widgetList<Text>(find.descendant(of: find.byType(WidgetNotificationRichBody), matching: find.byType(Text)))
        .map((t) => t.textSpan?.toPlainText() ?? t.data ?? '').join('\n');
    expect(richTexts, contains('Sistem membatalkan Event anda :'));
    expect(richTexts, contains('Nama : Kabel Putus Margonda'));
    expect(richTexts, contains('Waktu Terbit : 20 Nov 2026, 13:45'));
    expect(richTexts, isNot(contains('Waktu Terbit : 20 Nov 2026, 13:45 WIB')));
    expect(richTexts, contains('Sistem telah mengubah Event anda yang bernama PJU Padam UI menjadi Broadcasting'));
    expect(richTexts, contains('Sistem telah mengubah Triase Event anda bernama Pipa Gardu Bocor menjadi Darurat (P1)'));
    expect(richTexts, contains('Elapsed Time : 25 mnt'));
    expect(richTexts, contains('Proses Terakhir :'));
    expect(richTexts, contains('Alasan : Mendekati panel tegangan.'));

    // Verify colored spans (membatalkan red, Broadcasting orange, Darurat P1 red) & pure black base text
    final allSpans = tester.widgetList<Text>(find.descendant(of: find.byType(WidgetNotificationRichBody), matching: find.byType(Text)))
        .expand((t) => (t.textSpan is TextSpan) ? (t.textSpan! as TextSpan).children ?? const <InlineSpan>[] : const <InlineSpan>[])
        .whereType<TextSpan>().toList();
    expect(allSpans.any((s) => s.text == 'membatalkan' && s.style?.color == const Color(0xFFB42318) && s.style?.fontWeight == FontWeight.w700), isTrue);
    expect(allSpans.any((s) => s.text == 'Broadcasting' && s.style?.color == const Color(0xFFB33807) && s.style?.fontWeight == FontWeight.w700), isTrue);
    expect(allSpans.any((s) => s.text == 'Darurat (P1)' && s.style?.color == const Color(0xFFB42318) && s.style?.fontWeight == FontWeight.w700), isTrue);
    expect(allSpans.any((s) => s.text == 'Nama : ' && s.style?.color == Colors.black && s.style?.fontWeight == FontWeight.w700), isTrue);

    ctrl.dispose();
  });

  testWidgets('Peer User accept (bold green) and cancel (bold red) templates render bold black event title, pure black text, and mini circle avatar', (tester) async {
    final peerAccept = WidgetNotificationMessage.fromMap({
      'id': 'usr:accept:EV01:usr_rina:1', 'incident_id': 'EV01', 'sender_type': 'user',
      'sender_id': 'usr_rina', 'sender_name': 'Rina Relawan', 'sender_avatar_color': '#0F766E',
      'text': 'Rina Relawan telah menerima penawaran Event Kebakaran Gardu Kukusan',
      'created_at': '2026-11-20T07:30:00Z', 'timestamp_wib': '14:30 WIB', 'queue_seq': 2,
      'user_meta': {'kind': 'volunteer_accepted', 'actor_name': 'Rina Relawan', 'event_title': 'Kebakaran Gardu Kukusan'},
    });
    final peerCancel = WidgetNotificationMessage.fromMap({
      'id': 'usr:aband:EV02:usr_ahmad:2', 'incident_id': 'EV02', 'sender_type': 'user',
      'sender_id': 'usr_ahmad', 'sender_name': 'Ahmad Relawan', 'sender_avatar_color': '#1D4ED8',
      'text': 'Ahmad Relawan telah membatalkan Event Banjir Jl Margonda',
      'created_at': '2026-11-20T07:25:00Z', 'timestamp_wib': '14:25 WIB', 'queue_seq': 1,
      'user_meta': {'kind': 'volunteer_abandoned', 'actor_name': 'Ahmad Relawan', 'event_title': 'Banjir Jl Margonda', 'note': 'Ban kempes'},
    });

    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ctrl = WidgetNotificationController(initialMessages: [peerAccept, peerCancel]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WidgetNotificationBoxDialog(controller: ctrl))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('widget_user_template_volunteer_accepted_EV01')), findsOneWidget);
    expect(find.byKey(const Key('widget_user_template_volunteer_abandoned_EV02')), findsOneWidget);
    expect(find.byKey(const Key('widget_chat_user_avatar_usr:accept:EV01:usr_rina:1')), findsOneWidget);
    expect(find.byKey(const Key('widget_chat_user_avatar_usr:aband:EV02:usr_ahmad:2')), findsOneWidget);

    final richTexts = tester.widgetList<Text>(find.descendant(of: find.byType(WidgetNotificationRichBody), matching: find.byType(Text)))
        .map((t) => t.textSpan?.toPlainText() ?? t.data ?? '').join('\n');
    expect(richTexts, contains('Rina Relawan telah menerima penawaran Event Kebakaran Gardu Kukusan'));
    expect(richTexts, contains('Ahmad Relawan telah membatalkan Event Banjir Jl Margonda'));
    expect(richTexts, contains('Alasan : Ban kempes'));

    final spans = tester.widgetList<Text>(find.descendant(of: find.byType(WidgetNotificationRichBody), matching: find.byType(Text)))
        .expand((t) => (t.textSpan is TextSpan) ? (t.textSpan! as TextSpan).children ?? const <InlineSpan>[] : const <InlineSpan>[])
        .whereType<TextSpan>().toList();
    expect(spans.any((s) => s.text == 'menerima penawaran' && s.style?.color == const Color(0xFF147236) && s.style?.fontWeight == FontWeight.w700), isTrue);
    expect(spans.any((s) => s.text == 'membatalkan' && s.style?.color == const Color(0xFFB42318) && s.style?.fontWeight == FontWeight.w700), isTrue);
    expect(spans.any((s) => s.text == 'Kebakaran Gardu Kukusan' && s.style?.color == Colors.black && s.style?.fontWeight == FontWeight.w700), isTrue);
    expect(spans.any((s) => s.text == 'Banjir Jl Margonda' && s.style?.color == Colors.black && s.style?.fontWeight == FontWeight.w700), isTrue);

    ctrl.dispose();
  });

  testWidgets('Kalceria chatbox grouping puts day-start divider pills, scrolls chronologically to bottom, and restores bottom via jump button', (tester) async {
    final refNow = DateTime.utc(2026, 11, 20, 8, 0);
    final oldDayMsg = WidgetNotificationMessage(
      id: 'm_old', incidentId: 'E1', senderType: WidgetNotificationSenderType.system,
      senderId: 'system:commensys', senderName: 'Commensys System', senderAvatarAsset: kCommensysSystemAvatarAsset,
      text: 'Sistem menyiarkan Event Hari Lama', createdAt: DateTime.utc(2026, 11, 18, 2, 15), timestampLabel: '09:15', tzOffsetMinutes: 420,
    );
    final yestMsg = WidgetNotificationMessage(
      id: 'm_yest', incidentId: 'E2', senderType: WidgetNotificationSenderType.user,
      senderId: 'usr_rina', senderName: 'Rina Relawan', text: 'Rina Relawan telah menerima penawaran Event Simpang UI',
      createdAt: DateTime.utc(2026, 11, 19, 13, 30), timestampLabel: '20:30', tzOffsetMinutes: 420,
    );
    final todayItems = List<WidgetNotificationMessage>.generate(6, (i) => WidgetNotificationMessage(
      id: 'm_today_$i', incidentId: 'ET$i', senderType: WidgetNotificationSenderType.user,
      senderId: 'usr_vol_$i', senderName: 'Relawan $i', text: 'Relawan $i telah menerima penawaran Event Kejadian #$i',
      createdAt: DateTime.utc(2026, 11, 20, 1, 45 + i * 5), timestampLabel: '08:${(45 + i * 5).toString().padLeft(2, '0')}', tzOffsetMinutes: 420,
    ));

    final sections = groupWidgetNotificationsByDay([todayItems.last, oldDayMsg, yestMsg, ...todayItems.sublist(0, 5)], referenceUtc: refNow, tzOffsetMinutes: 420);
    expect(sections.length, 3);
    expect(sections[0].label, '18 November 2026 09:15');
    expect(sections[1].label, 'Kemarin 20:30');
    expect(sections[2].label, 'Hari Ini 08:45');
    expect(sections[2].messages.last.id, 'm_today_5');
    final witaSections = groupWidgetNotificationsByDay([
      WidgetNotificationMessage(
        id: 'm_wita', incidentId: 'EW1', senderType: WidgetNotificationSenderType.system,
        senderId: 'system:commensys', senderName: 'Commensys System',
        text: 'Uji zona waktu WITA', createdAt: DateTime.utc(2026, 11, 20, 1, 45), timestampLabel: '09:45', tzOffsetMinutes: 480,
      ),
    ], referenceUtc: refNow, tzOffsetMinutes: 480);
    expect(witaSections.first.label, 'Hari Ini 09:45');

    tester.view.physicalSize = const Size(360, 560);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = WidgetNotificationController(initialMessages: [oldDayMsg, yestMsg, ...todayItems]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WidgetNotificationBoxDialog(controller: ctrl))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('widget_notification_list')), findsOneWidget);
    expect(find.byType(WidgetNotificationDayPill), findsWidgets);
    // Scrolled to newest item at bottom initially -> scroll-to-bottom button is hidden
    expect(find.byKey(const Key('widget_chatbox_m_today_5')), findsOneWidget);
    expect(find.byKey(const Key('widget_notification_scroll_bottom_btn')), findsNothing);

    // Drag downward to scroll upward into older history -> jump-to-latest button appears
    await tester.drag(find.byKey(const Key('widget_notification_list')), const Offset(0, 420));
    await tester.pumpAndSettle();
    final jumpBtn = find.byKey(const Key('widget_notification_scroll_bottom_btn'));
    expect(jumpBtn, findsOneWidget);
    expect(tester.getRect(jumpBtn).size.width, greaterThanOrEqualTo(44.0));

    // Tap jump-to-latest button -> smoothly scrolls back to bottom and hides button
    await tester.tap(jumpBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('widget_chatbox_m_today_5')), findsOneWidget);
    expect(find.byKey(const Key('widget_notification_scroll_bottom_btn')), findsNothing);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  test('Revoked volunteers receive widget notifications for cancelled & resolved events and detach from Incident state', () {
    const volSession = AuthSession(
      userId: 'usr_vol_ahmad', username: 'ahmad', displayName: 'Ahmad Relawan',
      role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok-vol',
    );
    final resMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.resolved', 'id': 'inc-v-1', 'status': 'resolved',
      'title': 'Pohon Roboh Jl Kober', 'reporter_ref': 'usr_owner',
      'accepted_by': null, 'accepted_volunteers': <String>[],
      'revoked_volunteer_ids': ['usr_vol_ahmad'], 'volunteer_queue_seqs': {'usr_vol_ahmad': 4},
      'updated_at': '2026-11-21T07:00:00Z',
    }, volSession);
    expect(resMsg, isNotNull);
    expect(resMsg!.id, 'sys:vol_event:inc-v-1:usr_vol_ahmad:resolved');
    expect(resMsg.queueSeq, 4);
    expect(resMsg.text, 'Event Pohon Roboh Jl Kober yang Anda ambil dianggap telah selesai.');

    final cancelMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.purged', 'id': 'inc-v-2', 'status': 'cancelled',
      'title': 'Gardu Korslet', 'reporter_ref': 'usr_owner',
      'revoked_volunteer_ids': ['usr_vol_ahmad'], 'volunteer_queue_seqs': {'usr_vol_ahmad': 5},
      'updated_at': '2026-11-21T07:05:00Z',
    }, volSession);
    expect(cancelMsg, isNotNull);
    expect(cancelMsg!.id, 'sys:vol_event:inc-v-2:usr_vol_ahmad:cancelled');
    expect(cancelMsg.queueSeq, 5);
    expect(cancelMsg.text, 'Event Gardu Korslet yang Anda ambil telah dibatalkan.');

    final nonParticipant = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.resolved', 'id': 'inc-v-1', 'status': 'resolved',
      'title': 'Pohon Roboh Jl Kober', 'reporter_ref': 'usr_owner',
      'revoked_volunteer_ids': ['usr_vol_other'],
    }, volSession);
    expect(nonParticipant, isNull);

    final acceptedInc = Incident(
      id: 'inc-v-1', title: 'Pohon Roboh Jl Kober', description: 'Menutup akses',
      category: 'Fasilitas', urgency: 'P2', status: 'accepted',
      latitude: -6.36, longitude: 106.82, createdAt: DateTime.utc(2026, 11, 21, 6),
      reporterRef: 'usr_owner', acceptedBy: 'usr_vol_ahmad', acceptedVolunteers: ['usr_vol_ahmad'],
    );
    final merged = mergePipelineEvent(acceptedInc, {
      'type': 'incident.resolved', 'id': 'inc-v-1', 'status': 'resolved',
      'accepted_by': null, 'accepted_volunteers': <String>[],
    });
    expect(merged.status, 'resolved');
    expect(merged.acceptedBy, isNull);
    expect(merged.acceptedVolunteers, isEmpty);
  });

  testWidgets('Recommended notification renders bold blue Recommended, Picture 2 metadata without WIB, bold App category & Laya triage percentage color', (tester) async {
    final recP2 = WidgetNotificationMessage.fromMap({
      'id': 'sys:rec:REC01', 'incident_id': 'REC01', 'sender_type': 'system',
      'sender_id': 'system:commensys', 'sender_name': 'Commensys System',
      'sender_avatar_asset': kCommensysSystemAvatarAsset, 'tz_offset_minutes': 540,
      'created_at': '2026-11-20T17:09:00Z', 'timestamp_local': '02:09',
      'rec_meta': {
        'event_title': 'Kabel Menjuntai di Jl. Margonda',
        'published_at': '2026-11-20T13:52:00Z', 'published_no_wib': '20 Nov 2026, 22:52',
        'elapsed_seconds': 1312, 'elapsed_text': '21 mnt 52 dtk',
        'last_process': 'broadcast', 'category': 'facility', 'triage': 'P2', 'match_percent': 34,
      },
    });
    final recP1 = WidgetNotificationMessage.fromMap({
      'id': 'sys:rec:REC02', 'incident_id': 'REC02', 'sender_type': 'system',
      'sender_id': 'system:commensys', 'sender_name': 'Commensys System',
      'sender_avatar_asset': kCommensysSystemAvatarAsset, 'tz_offset_minutes': 420,
      'created_at': '2026-11-20T17:10:00Z',
      'rec_meta': {
        'event_title': 'Kebakaran Gardu', 'published_at': '2026-11-20T17:00:00Z',
        'published_no_wib': '', 'elapsed_seconds': 600, 'elapsed_text': '10 mnt',
        'last_process': 'offered', 'category': 'fire', 'triage': 'P1', 'match_percent': 82,
      },
    });
    expect(recP2.timestampLabel, '02:09');
    expect(recP1.timestampLabel, '00:10');

    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = WidgetNotificationController(initialMessages: [recP2, recP1]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WidgetNotificationBoxDialog(controller: ctrl))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('widget_rec_template_REC01')), findsOneWidget);
    expect(find.byKey(const Key('widget_rec_template_REC02')), findsOneWidget);
    expect(find.textContaining('WIB'), findsNothing);

    final recTexts = tester.widgetList<Text>(find.descendant(of: find.byKey(const Key('widget_rec_template_REC01')), matching: find.byType(Text))).toList();
    final headerText = recTexts.firstWhere((t) => t.data == 'Recommended');
    expect(headerText.style?.color, AppTokens.royalBlueAccent);
    expect(headerText.style?.fontWeight, FontWeight.w700);

    final catText = recTexts.firstWhere((t) => t.data == 'Fasilitas');
    expect(catText.style?.color, AppTokens.navyCanvasMid);
    expect(catText.style?.fontWeight, FontWeight.w800);

    final pctText = recTexts.firstWhere((t) => t.data == '34%');
    expect(pctText.style?.color, const Color(0xFFB33807));
    expect(pctText.style?.fontWeight, FontWeight.w800);

    final p1Texts = tester.widgetList<Text>(find.descendant(of: find.byKey(const Key('widget_rec_template_REC02')), matching: find.byType(Text))).toList();
    expect(p1Texts.firstWhere((t) => t.data == 'Kebakaran').style?.color, AppTokens.p1Fill);
    expect(p1Texts.firstWhere((t) => t.data == '82%').style?.color, const Color(0xFFB42318));
    ctrl.dispose();
  });

  testWidgets('Moderation report notification renders System Commensys bubble with Bold Black ID, Italic Quoted Reason & Red Non-Bold reply', (tester) async {
    final parsed = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'moderation.notification',
      'target_user_id': 'usr_wahibjosh',
      'report_id': 'DIWB806868',
      'notification': {
        'id': 'sys:report_resp:DIWB806868:reported:1',
        'incident_id': 'DIWB806868',
        'sender_type': 'system',
        'sender_id': 'system:commensys',
        'sender_name': 'Commensys System',
        'sender_avatar_asset': kCommensysSystemAvatarAsset,
        'created_at': '2026-11-21T15:05:00Z',
        'tz_offset_minutes': 420,
        'text': 'Mengenai Laporan DIWB806868\nAlasan : "oaooafoaaofmoamoaemoamfoaef"\nMohon perbaiki titik koordinat Anda.',
        'report_meta': {
          'report_id': 'DIWB806868',
          'reason': 'oaooafoaaofmoamoaemoamfoaef',
          'admin_response': 'Mohon perbaiki titik koordinat Anda.',
          'recipient_role': 'reported',
          'recipient_user_id': 'usr_wahibjosh',
        },
      },
    }, null);
    expect(parsed, isNotNull);
    expect(parsed!.senderType, WidgetNotificationSenderType.system);
    expect(parsed.reportMeta?.reportId, 'DIWB806868');

    final secondMsg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'moderation.notification',
      'target_user_id': 'usr_wahibjosh',
      'report_id': 'DIWB806868',
      'notification': {
        'id': 'sys:report_resp:DIWB806868:reported:2',
        'incident_id': 'DIWB806868',
        'sender_type': 'system',
        'sender_id': 'system:commensys',
        'sender_name': 'Commensys System',
        'sender_avatar_asset': kCommensysSystemAvatarAsset,
        'created_at': '2026-11-21T15:06:00Z',
        'tz_offset_minutes': 420,
        'text': 'Mengenai Laporan DIWB806868\nAlasan : "oaooafoaaofmoamoaemoamfoaef"\nPesan lanjutan kedua dari Admin CAD.',
        'report_meta': {
          'report_id': 'DIWB806868',
          'reason': 'oaooafoaaofmoamoaemoamfoaef',
          'admin_response': 'Pesan lanjutan kedua dari Admin CAD.',
          'recipient_role': 'reported',
          'recipient_user_id': 'usr_wahibjosh',
        },
      },
    }, null)!;

    final ctrl = WidgetNotificationController(initialMessages: [parsed, secondMsg]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WidgetNotificationBoxDialog(controller: ctrl))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('widget_report_template_sys:report_resp:DIWB806868:reported:1')), findsOneWidget);
    expect(find.byKey(const Key('widget_report_template_sys:report_resp:DIWB806868:reported:2')), findsOneWidget);
    final respText = tester.widget<Text>(find.byKey(const Key('widget_report_response_sys:report_resp:DIWB806868:reported:1')));
    expect(respText.data, 'Mohon perbaiki titik koordinat Anda.');
    expect(respText.style?.color, const Color(0xFFB42318));
    expect(respText.style?.fontWeight, FontWeight.w400);
    final respText2 = tester.widget<Text>(find.byKey(const Key('widget_report_response_sys:report_resp:DIWB806868:reported:2')));
    expect(respText2.data, 'Pesan lanjutan kedua dari Admin CAD.');
    expect(respText2.style?.color, const Color(0xFFB42318));
    expect(respText2.style?.fontWeight, FontWeight.w400);
    expect(find.textContaining('Mengenai Laporan DIWB806868', findRichText: true), findsNWidgets(2));
    expect(find.textContaining('"oaooafoaaofmoamoaemoamfoaef"', findRichText: true), findsNWidgets(2));
    ctrl.dispose();
  });
}
