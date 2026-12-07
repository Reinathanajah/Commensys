import 'dart:convert';

import 'package:commencys/screens/alerts_screen.dart';
import 'package:commencys/services/app_config.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/offline/offline_queue_storage.dart';
import 'package:commencys/services/offline/queued_submission.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/settings/backend_connection_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';
import '../helpers/reporter_fakes.dart';

void main() {
  testWidgets('AlertsScreen updates on WS incident frames, filters Disiarkan/Selesai & executes volunteer accept/resolve',
      (tester) async {
    final channels = <FakeWebSocketChannel>[];
    final state = <String, dynamic>{
      'incidents': <Map<String, dynamic>>[
        {
          'id': 'inc-a', 'title': 'Gardu Korslet', 'description': 'Asap',
          'category': 'fire', 'urgency': 'P1', 'status': 'broadcast',
          'reporter_ref': 'usr_rep_creator',
          'latitude': -6.36, 'longitude': 106.83, 'location_source': 'gps',
          'created_at': '2026-11-14T12:00:00Z',
        },
      ],
    };
    final api = buildIntegrate02Api(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'jwt-vol',
        'user': {'id': 'usr_vol_ahmad', 'username': 'vol-ahmad', 'display_name': 'Ahmad', 'role': 'volunteer'},
      });
    final socket = CoordinationSocket(
      url: 'ws://127.0.0.1:8000/ws/alerts',
      channelFactory: (_) {
        final ch = FakeWebSocketChannel();
        channels.add(ch);
        return ch;
      },
    )..connect();

    await tester.pumpWidget(MaterialApp(home: AlertsScreen(api: api, socket: socket, authSession: auth)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Gardu Korslet'), findsOneWidget);
    expect(find.byKey(const Key('alerts_filter_pill_accepted')), findsOneWidget);
    expect(find.byKey(const Key('alerts_lapis_legit_legend')), findsOneWidget);
    expect(find.text('Broadcasting'), findsOneWidget);

    // Simulate incoming WS incident.created -> triggers REST refresh automatically
    (state['incidents'] as List<Map<String, dynamic>>).add({
      'id': 'inc-b', 'title': 'Banjir Kanal', 'description': 'Meluap',
      'category': 'other', 'urgency': 'P2', 'status': 'resolved',
      'reporter_ref': 'usr_rep_creator',
      'latitude': -6.36, 'longitude': 106.83, 'location_source': 'gps',
      'created_at': '2026-11-14T11:55:00Z',
    });
    channels.first.incoming.add(jsonEncode({'type': 'incident.created', 'id': 'inc-b'}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Banjir Kanal'), findsOneWidget);

    // Filter Selesai -> only Banjir Kanal visible
    await tester.tap(find.byKey(const Key('alerts_filter_pill_resolved')));
    await tester.pump();
    expect(find.text('Gardu Korslet'), findsNothing);
    expect(find.text('Banjir Kanal'), findsOneWidget);

    // Back to Semua & tap chevron arrow -> non-creator taps Ambil -> appears in Ditangani & Ambil turns dimmed
    await tester.tap(find.byKey(const Key('alerts_filter_pill_all')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-a')));
    await tester.pumpAndSettle();
    final activeTake = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_take_btn')));
    expect(activeTake.onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('home_ticket_detail_take_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Offered'), findsOneWidget);

    await tester.tap(find.byKey(const Key('alerts_filter_pill_accepted')));
    await tester.pump();
    expect(find.text('Gardu Korslet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-a')));
    await tester.pumpAndSettle();
    final dimmedTake = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_take_btn')));
    expect(dimmedTake.onPressed, isNull);
    expect(find.byKey(const Key('home_ticket_detail_resolve_btn')), findsNothing);
    await tester.tap(find.byKey(const Key('home_ticket_detail_close_btn')));
    await tester.pumpAndSettle();

    // Creator side opens accepted ticket -> dimmed Batalkan + active forest green Selesai -> moves to Selesai tab
    auth.sessionNotifier.value = AuthSession.fromApiPayload({
      'access_token': 'jwt-rep',
      'user': {'id': 'usr_rep_creator', 'username': 'creator', 'display_name': 'Pembuat', 'role': 'reporter'},
    });
    await tester.pump();
    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-a')));
    await tester.pumpAndSettle();
    final dimmedCancel = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_cancel_btn')));
    expect(dimmedCancel.onPressed, isNull);
    expect(find.byKey(const Key('home_ticket_detail_resolve_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('home_ticket_detail_resolve_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('alerts_filter_pill_resolved')));
    await tester.pump();
    expect(find.text('Gardu Korslet'), findsOneWidget);
    expect(find.text('Finished'), findsWidgets);

    socket.dispose();
    auth.dispose();
    api.dispose();
  });

  testWidgets('BackendConnectionCard persists Base URL across storage reload, reconnects socket & flushes offline queue',
      (tester) async {
    final store = MemConfigStorage();
    AppConfig.configureStorage(store);
    final openedUrls = <String>[];
    final state = <String, dynamic>{};
    final api = buildIntegrate02Api(state);
    final socket = CoordinationSocket(
      channelFactory: (uri) {
        openedUrls.add(uri.toString());
        return FakeWebSocketChannel();
      },
    );
    final queue = OfflineSubmissionQueue(api: api, store: MemoryOfflineQueueStore());
    await queue.enqueue(QueuedSubmission(
      idempotencyKey: 'cfg-flush-1', type: 'sos',
      payload: {'latitude': -6.36, 'longitude': 106.83, 'location_source': 'gps'},
      queuedAt: DateTime(2026),
    ));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: BackendConnectionCard(
              api: api,
              socket: socket,
              offlineQueue: queue,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.enterText(find.byType(TextField), 'http://192.168.10.55:8000/');
    await tester.ensureVisible(find.text('Simpan & Uji Koneksi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simpan & Uji Koneksi'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(AppConfig.baseUrl, 'http://192.168.10.55:8000');
    expect(store.value, 'http://192.168.10.55:8000');
    expect(openedUrls.last, 'ws://192.168.10.55:8000/ws/alerts');
    expect(find.textContaining('Terhubung'), findsOneWidget);

    // Verify Kirim Antrean button flushes pending SOS cleanly
    await tester.ensureVisible(find.text('Kirim Antrean (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kirim Antrean (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(queue.pendingCount, 0);

    // Simulate cold reload restoring from storage
    AppConfig.setBaseUrl('http://localhost:8000');
    expect(await AppConfig.loadSavedBaseUrl(), 'http://192.168.10.55:8000');

    await AppConfig.resetBaseUrl();
    queue.dispose();
    socket.dispose();
    api.dispose();
  });

  testWidgets('AlertsScreen inherits See Ticket cards & detail dialog with own Batalkan vs green Ambil and Recommended/Not Recommended', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final state = <String, dynamic>{
      'incidents': <Map<String, dynamic>>[
        {
          'id': 'inc-mine', 'title': 'Lampu Jalan Mati', 'description': 'Gelap total',
          'category': 'facility', 'urgency': 'P3', 'status': 'broadcast',
          'reporter_ref': 'usr_wahibjosh', 'reporter_name': 'Wahib Josh',
          'latitude': -6.36, 'longitude': 106.83, 'created_at': '2026-11-18T12:00:00Z',
          'survey_match': {'score': 0.34, 'recommended': true},
        },
        {
          'id': 'inc-other', 'title': 'Pohon Tumbang Utara', 'description': 'Butuh gergaji',
          'category': 'facility', 'urgency': 'P2', 'status': 'broadcast',
          'reporter_ref': 'usr_vol_ahmad', 'reporter_name': 'Ahmad Relawan',
          'latitude': -6.36, 'longitude': 106.83, 'created_at': '2026-11-18T11:50:00Z',
          'survey_match': {'score': 0.55, 'recommended': true},
        },
      ],
    };
    final api = buildIntegrate02Api(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'jwt-rep',
        'user': {'id': 'usr_wahibjosh', 'username': 'wahibjosh', 'display_name': 'Wahib Josh', 'role': 'reporter'},
      });
    final socket = CoordinationSocket(channelFactory: (_) => FakeWebSocketChannel());

    await tester.pumpWidget(MaterialApp(home: AlertsScreen(api: api, socket: socket, authSession: auth)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home_ticket_front_card_inc-mine')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_front_card_inc-other')), findsOneWidget);

    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-mine')));
    await tester.pumpAndSettle();
    expect(find.text('Not Recommended'), findsOneWidget);
    expect(find.byKey(const Key('ticket_detail_recommendation_bar')), findsOneWidget);
    expect(find.textContaining('34%'), findsNothing);
    final minePrio = tester.widget<Container>(find.byKey(const Key('ticket_detail_priority_badge'))).decoration! as BoxDecoration;
    expect(minePrio.color, const Color(0xFF188642));
    expect(find.descendant(of: find.byKey(const Key('ticket_detail_priority_badge')), matching: find.text('Normal')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_cancel_btn')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_take_btn')), findsNothing);
    await tester.tap(find.byKey(const Key('home_ticket_detail_close_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-other')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('Recommended')), findsOneWidget);
    expect(find.byKey(const Key('ticket_detail_recommendation_bar')), findsOneWidget);
    final otherPrio = tester.widget<Container>(find.byKey(const Key('ticket_detail_priority_badge'))).decoration! as BoxDecoration;
    expect(otherPrio.color, const Color(0xFFC94A0A));
    expect(find.descendant(of: find.byKey(const Key('ticket_detail_priority_badge')), matching: find.text('Moderate')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_take_btn')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_cancel_btn')), findsNothing);
    await tester.tap(find.byKey(const Key('home_ticket_detail_take_btn')));
    await tester.pumpAndSettle();
    expect(state['incidents'][1]['status'], 'accepted');

    socket.dispose();
    auth.dispose();
    api.dispose();
  });
}
