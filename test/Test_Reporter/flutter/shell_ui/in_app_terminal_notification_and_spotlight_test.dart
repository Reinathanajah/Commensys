import 'dart:convert';

import 'package:commencys/app_shell.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/audio/audio_playback_backend.dart';
import 'package:commencys/services/audio/incident_audio_player_service.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/event_notification_dispatcher.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';
import '../../../Test_Support/flutter/fake_ws_channel.dart';

class _SilentAudioBackend implements AudioPlaybackBackend {
  @override
  Stream<Duration> get onPositionChanged => const Stream.empty();
  @override
  Stream<Duration> get onDurationChanged => const Stream.empty();
  @override
  Stream<void> get onComplete => const Stream.empty();
  @override
  Stream<String> get onError => const Stream.empty();
  @override
  Future<void> play(String url, {String? authorizationHeader}) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

ApiClient _buildShellApi(List<Map<String, dynamic>> incidents, FakeWebSocketChannel ch) => ApiClient(
  baseUrl: 'http://127.0.0.1:8000',
  client: MockClient((req) async {
    if (req.url.path == '/api/incidents' && req.method == 'GET') return http.Response(jsonEncode(incidents), 200);
    if (req.url.path == '/api/incidents/inc-cancel-1/cancel') {
      incidents.removeWhere((e) => e['id'] == 'inc-cancel-1');
      ch.incoming.add(jsonEncode({'type': 'incident.cancelled', 'id': 'inc-cancel-1', 'title': 'Lampu PJU Mati Simpang UI', 'reporter_ref': 'usr_rep_1', 'status': 'cancelled', 'purged': true}));
      return http.Response(jsonEncode({'id': 'inc-cancel-1', 'title': 'Lampu PJU Mati Simpang UI', 'status': 'cancelled', 'purged': true}), 200);
    }
    if (req.url.path == '/api/incidents/inc-resolve-1/resolve') {
      incidents[0]['status'] = 'resolved';
      incidents[0]['card_stripes'] = ['resolved'];
      ch.incoming.add(jsonEncode({'type': 'incident.resolved', 'id': 'inc-resolve-1', 'title': 'Pipa Bocor Utama', 'reporter_ref': 'usr_rep_1', 'status': 'resolved'}));
      return http.Response(jsonEncode(incidents[0]), 200);
    }
    if (req.url.path == '/api/users/directory') return http.Response('[]', 200);
    if (req.url.path == '/api/notifications') return http.Response(jsonEncode({'ver': 'v1', 'items': []}), 200);
    if (req.url.path == '/api/incidents/home-calendar' || req.url.path == '/api/incidents/home-stats') return http.Response('{}', 200);
    return http.Response('{}', 200);
  }),
);

void main() {
  testWidgets('AppShell shows cancel banner without Lihat and runs 3-step Lihat animations to Selesai Event Detail', (tester) async {
    SharedPreferences.setMockInitialValues({'commensys.notifications_enabled': true});
    AppNotificationPreferences.enabled.value = true;
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final rows = <Map<String, dynamic>>[
      {'id': 'inc-resolve-1', 'title': 'Pipa Bocor Utama', 'description': 'Air meluap', 'category': 'facility', 'urgency': 'P2', 'status': 'broadcast', 'reporter_ref': 'usr_rep_1', 'reporter_name': 'Wahib Josh', 'latitude': -6.36, 'longitude': 106.83, 'created_at': '2026-11-21T08:00:00Z'},
      {'id': 'inc-cancel-1', 'title': 'Lampu PJU Mati Simpang UI', 'description': 'Gelap total', 'category': 'facility', 'urgency': 'P3', 'status': 'broadcast', 'reporter_ref': 'usr_rep_1', 'reporter_name': 'Wahib Josh', 'latitude': -6.361, 'longitude': 106.831, 'created_at': '2026-11-21T07:00:00Z'},
    ];
    final wsChannel = FakeWebSocketChannel();
    final api = _buildShellApi(rows, wsChannel);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'jwt-rep',
        'user': {'id': 'usr_rep_1', 'username': 'wahib', 'display_name': 'Wahib Josh', 'role': 'reporter'},
      });
    final socket = CoordinationSocket(url: 'ws://127.0.0.1:8000/ws/alerts', channelFactory: (_) => wsChannel);
    final audio = IncidentAudioPlayerService(backend: _SilentAudioBackend());
    addTearDown(() { socket.dispose(); auth.dispose(); api.dispose(); audio.dispose(); });

    await tester.pumpWidget(MaterialApp(
      home: AppShell(initialTab: 2, api: api, socket: socket, authSession: auth, location: FakeLocationService(), audioPlayer: audio),
    ));
    await tester.pumpAndSettle();

    // 1. Non-terminal WS frames do NOT show the bell banner.
    wsChannel.incoming.add(jsonEncode({'type': 'incident.offered', 'id': 'inc-resolve-1', 'offered_to': 'usr_rep_1', 'title': 'Pipa Bocor Utama'}));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app_event_notification_snackbar')), findsNothing);

    // 2. Navigate to Laporan & cancel inc-cancel-1 -> bold red dibatalkan, white bell, zero Lihat.
    await tester.tap(find.text('Laporan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-cancel-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_ticket_detail_cancel_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app_event_notification_snackbar')), findsOneWidget);
    final cancelText = tester.widget<Text>(find.byKey(const Key('app_event_notification_text'))).textSpan!.toPlainText();
    expect(cancelText, 'Event Lampu PJU Mati Simpang UI telah berhasil dibatalkan');
    expect(find.byKey(const Key('app_event_notification_lihat_btn')), findsNothing);

    // 3. Switch back to SOS tab -> resolve inc-resolve-1 from Home pile -> shows selesai banner + Lihat.
    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-resolve-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_ticket_detail_resolve_btn')));
    await tester.pumpAndSettle();

    final resolveSpan = tester.widget<Text>(find.byKey(const Key('app_event_notification_text'))).textSpan! as TextSpan;
    expect(resolveSpan.toPlainText(), 'Event Pipa Bocor Utama telah selesai');
    final lihatBtn = find.byKey(const Key('app_event_notification_lihat_btn'));
    expect(lihatBtn, findsOneWidget);

    // 4. Tap Lihat -> orderly 3 steps: Alerts page -> Selesai pill -> open detail showing Selesai!
    await tester.tap(lihatBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Laporan & Peringatan'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 450));
    final resolvedPill = find.byKey(const Key('alerts_filter_pill_resolved'));
    expect(resolvedPill, findsOneWidget);
    await tester.pumpAndSettle();

    expect(find.byType(HomeTicketDetailDialog), findsOneWidget);
    final stageLabel = tester.widget<Text>(find.byKey(const Key('ticket_detail_stage_label')));
    expect(stageLabel.data, 'Selesai');
    expect(stageLabel.style?.color, const Color(0xFF15803D));
    await tester.tap(find.byKey(const Key('home_ticket_detail_close_btn')));
    await tester.pumpAndSettle();

    // 5. While viewing Page HP Dummy (/widget-home route), in-app snackbar banner stays hidden.
    await tester.tap(find.byKey(const Key('rail_open_phone_dummy_btn')));
    await tester.pumpAndSettle();
    wsChannel.incoming.add(jsonEncode({'type': 'incident.resolved', 'id': 'inc-ext-9', 'reporter_ref': 'usr_rep_1', 'title': 'Taman Kota'}));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app_event_notification_snackbar')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
