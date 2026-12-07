import 'dart:convert';

import 'package:animations/animations.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/pipeline_event_merger.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/receipt/voice_note_waveform.dart';
import 'package:commencys/widgets/sos/home/home_see_ticket_pile.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/home/home_ticket_front_card.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_buffer_dialog.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_part1_step.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_part2_step.dart';
import 'package:commencys/widgets/sos/home/ticket_pile/kalceria_count_up_clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';
import '../../../Test_Support/flutter/fake_ws_channel.dart';

Incident _ticket(String id, {String urgency = 'P3', String cat = 'fasilitas', String status = 'acknowledged', String title = 'KEJADIAN MEDIS', DateTime? createdAt, Map<String, String> stamps = const {}}) {
  return Incident(
    id: id, title: title, description: 'Detail', category: cat, urgency: urgency, status: status,
    latitude: -6.36, longitude: 106.82, createdAt: createdAt ?? DateTime.utc(2026, 11, 18, 9, 0, 0),
    reporterName: 'Reinathan Ezkhiel', stageTimestamps: stamps,
  );
}

void main() {
  testWidgets('Form Laporan attaches live Voice Note & shows non-glow light-green bold SnackBar', (tester) async {
    final state = <String, dynamic>{};
    final api = buildStatefulFakeApi(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
    final liveLoc = LiveLocationController(locationService: FakeLocationService(), api: api, authSession: auth, enablePositionStream: false);
    await liveLoc.setManualPoint(const LatLng(-6.3672, 106.8284));
    final coh = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc);
    final recorder = FakeAudioRecorder();
    addTearDown(() async { coh.dispose(); liveLoc.dispose(); auth.dispose(); api.dispose(); await recorder.dispose(); });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (ctx) => ElevatedButton(
      onPressed: () => openInformEventBufferDialog(ctx, api: api, authSession: auth, liveLocation: liveLoc, coherence: coh, voiceRecorder: recorder),
      child: const Text('Buka Form'),
    )))));

    await tester.tap(find.text('Buka Form'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byKey(const Key('inform_cat_Fasilitas')));
    await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final voiceTile = find.byKey(const Key('inform_voice_btn'));
    expect(voiceTile, findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    expect(tester.widget<Text>(find.text('Suara')).style?.fontWeight, FontWeight.w700);

    await tester.tap(voiceTile);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const Key('voice_rolling_wave_line')), findsOneWidget);
    expect(find.text('Recording'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Recording')).style?.fontFamily, 'Arial');
    expect(tester.widget<Text>(find.text('Recording')).style?.fontWeight, FontWeight.w400);
    expect(find.text('Rekam Catatan Suara'), findsNothing);
    expect(find.text('Rekam Suara Darurat'), findsNothing);
    expect(find.text('Merekam langsung'), findsNothing);

    recorder.currentDb = -8.0;
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('00:02'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(find.text('Rekaman dijeda'), findsNothing);
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expect(find.byIcon(Icons.pause), findsOneWidget);

    await tester.tap(find.byTooltip('Lampirkan Catatan Suara'));
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 350));

    expect(tester.widget<Text>(find.text('Suara')).style?.color, Colors.white);
    expect(find.byKey(const Key('inform_voice_preview_box')), findsOneWidget);
    expect(find.text('Voice Note terlampir (00:02)'), findsNothing);
    expect(find.byType(VoiceNoteWaveformRow), findsOneWidget);
    expect(find.text('00:02'), findsOneWidget);
    expect(tester.widget<Text>(find.text('00:02')).style?.color, Colors.black);
    expect(find.byKey(const Key('inform_voice_remove_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final payload = state['lastPayload'] as Map<String, dynamic>;
    expect(payload['voice_duration'], '00:02');
    expect((payload['voice_data'] as String).isNotEmpty, isTrue);

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.backgroundColor, Colors.white);
    expect(snackBar.elevation, 0.0);
    final snackText = tester.widget<Text>(find.text('Event berhasil dikirim ke koordinasi komunitas.'));
    expect(snackText.style?.color, const Color(0xFF14532D));
    expect(snackText.style?.fontWeight, FontWeight.w700);
  });

  testWidgets('See Ticket unified white box, dashed empty box, borderless black icons, Times New Roman counter & category colors', (tester) async {
    var entries = <HomeTicketEntry>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(builder: (_, setState) => SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        HomeSeeTicketPile(entries: entries, isLoading: false, userRole: 'reporter', onRefresh: () {}),
        ElevatedButton(
          onPressed: () => setState(() => entries = entries.length == 2 ? [entries.first] : [HomeTicketEntry(incident: _ticket('T1')), HomeTicketEntry(incident: _ticket('T2', urgency: 'P1', cat: 'medis', status: 'queued_offline'))]),
          child: const Text('Toggle'),
        ),
      ]),
    )))));

    final outerBox = tester.widget<Container>(find.byKey(const Key('home_see_ticket_container')));
    expect((outerBox.decoration as BoxDecoration).color, Colors.white);
    expect(find.byKey(const Key('home_empty_dashed_box')), findsOneWidget);
    expect(find.text('See Ticket'), findsOneWidget);

    final seeTicketStyle = tester.widget<Text>(find.text('See Ticket')).style!;
    final countText = tester.widget<Text>(find.text('0'));
    expect(countText.style?.fontFamily, 'Times New Roman');
    expect(countText.style?.color, Colors.black);
    expect(countText.style!.fontSize! / seeTicketStyle.fontSize!, closeTo(1.2, 0.02));

    final refreshIcon = tester.widget<Icon>(find.byIcon(Icons.refresh_rounded));
    final refreshBtn = tester.widget<IconButton>(find.descendant(of: find.byKey(const Key('home_pile_refresh_btn')), matching: find.byType(IconButton)));
    expect(refreshBtn.style?.backgroundColor?.resolve({}), Colors.transparent);
    expect(refreshBtn.style?.foregroundColor?.resolve({}), Colors.black);
    expect(refreshIcon.size, 22);

    await tester.tap(find.text('Toggle'));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.byKey(const Key('home_empty_dashed_box')), findsNothing);
    final regularCat = tester.widget<Text>(find.text('Fasilitas'));
    expect(regularCat.style?.color, const Color(0xFF0E295E));
    expect(regularCat.style?.fontWeight, FontWeight.w800);
    final curatedSummary = tester.widget<Text>(find.descendant(of: find.byKey(const Key('home_ticket_front_card_T1')), matching: find.text('Kejadian medis')));
    expect(curatedSummary.style?.color, Colors.black);
    expect(curatedSummary.style?.fontWeight, FontWeight.w400);

    await tester.tap(find.byKey(const Key('home_pile_down_btn')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('Medis')).style?.color, const Color(0xFFB42318));
    expect(tester.widget<Text>(find.text('Menunggu jaringan')).style?.color, const Color(0xFFB42318));

    await tester.tap(find.text('Toggle'));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('Realtime WS status progression updates HomeSeeTicketPile strictly & Kalceria clock freezes on Finished', (tester) async {
    final fakeWs = FakeWebSocketChannel();
    final socket = CoordinationSocket(channelFactory: (_) => fakeWs);
    final api = buildStatefulFakeApi(<String, dynamic>{});
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
    final liveLoc = LiveLocationController(locationService: FakeLocationService(), api: api, authSession: auth, enablePositionStream: false);
    final coh = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc, socket: socket);

    final base = DateTime.utc(2026, 11, 18, 9, 0, 0);
    final inc = _ticket('INC-RT-1', status: 'queued_offline', createdAt: base);
    coh.recordLocalIncident(inc);
    expect(mergePipelineEvent(inc.copyWith(status: 'offered'), {'status': 'broadcast'}).status, 'offered');

    await tester.pumpWidget(MaterialApp(home: SosScreen(api: api, socket: socket, authSession: auth, liveLocation: liveLoc, coherence: coh)));
    socket.connect(url: 'ws://127.0.0.1:8000/ws', authToken: 'jwt.wahibjosh');
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<Text>(find.text('Menunggu jaringan')).style?.color, const Color(0xFFB42318));

    fakeWs.incoming.add(jsonEncode({'type': 'incident.broadcast', 'id': 'INC-RT-1', 'status': 'broadcast'}));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Text>(find.text('Broadcasting')).style?.color, const Color(0xFFC2410C));

    fakeWs.incoming.add(jsonEncode({'type': 'incident.offered', 'id': 'INC-RT-1', 'status': 'offered'}));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Text>(find.text('Offered')).style?.color, const Color(0xFF15803D));

    fakeWs.incoming.add(jsonEncode({'type': 'incident.resolved', 'id': 'INC-RT-1', 'status': 'resolved', 'stage_timestamps': {'resolved': '2026-11-18T09:05:09Z'}}));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Text>(find.text('Finished')).style?.color, const Color(0xFF1D4ED8));

    var fakeNow = DateTime.utc(2026, 11, 18, 9, 0, 5);
    var finished = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(builder: (_, setState) => Column(children: [
      HomeTicketFrontCard(entry: HomeTicketEntry(incident: _ticket('CLK-1', createdAt: base, status: finished ? 'resolved' : 'broadcast')), index: 0, total: 1, nowProvider: () => fakeNow),
      ElevatedButton(onPressed: () => setState(() => finished = true), child: const Text('Finish')),
    ])))));

    expect(find.byType(KalceriaClockIcon), findsOneWidget);
    final clkTxt = tester.widget<Text>(find.text('00:00:05'));
    expect(clkTxt.style?.color, Colors.black);
    expect(clkTxt.style?.fontWeight, FontWeight.w400);

    fakeNow = DateTime.utc(2026, 11, 18, 9, 0, 9);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:00:09'), findsOneWidget);

    await tester.tap(find.text('Finish'));
    await tester.pump();
    fakeNow = DateTime.utc(2026, 11, 18, 9, 2, 0);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('00:00:09'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    coh.dispose();
    liveLoc.dispose();
    socket.dispose();
    auth.dispose();
    api.dispose();
  });

  testWidgets('Tapping Form Laporan categories, Darurat, and Step 2 tiles preserves PageTransitionSwitcher state and zero border layout jitter', (tester) async {
    final state = <String, dynamic>{};
    final api = buildStatefulFakeApi(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
    final liveLoc = LiveLocationController(locationService: FakeLocationService(), api: api, authSession: auth, enablePositionStream: false);
    final coh = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc);
    final recorder = FakeAudioRecorder();
    addTearDown(() async { coh.dispose(); liveLoc.dispose(); auth.dispose(); api.dispose(); await recorder.dispose(); });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: InformEventBufferDialog(api: api, authSession: auth, liveLocation: liveLoc, coherence: coh, voiceRecorder: recorder),
    ))));
    await tester.pumpAndSettle();

    final switcherFinder = find.byType(PageTransitionSwitcher);
    final step1Elem = tester.element(find.byType(InformEventPart1Step));
    final part1Keys = [
      const Key('inform_cat_Medis'), const Key('inform_cat_Kebakaran'),
      const Key('inform_cat_Fasilitas'), const Key('inform_mode_sos_btn'),
    ];
    final initialPart1Rects = [for (final k in part1Keys) tester.getRect(find.byKey(k))];

    void expectSettledSharedAxis() {
      final sharedAxisFinder = find.descendant(of: switcherFinder, matching: find.byType(SharedAxisTransition));
      expect(sharedAxisFinder, findsOneWidget);
      final sat = tester.widget<SharedAxisTransition>(sharedAxisFinder);
      expect(sat.animation.value, 1.0);
      expect(sat.secondaryAnimation.value, 0.0);
      expect(sat.animation.isAnimating, isFalse);
      expect(sat.secondaryAnimation.isAnimating, isFalse);
    }

    for (final k in part1Keys) {
      await tester.tap(find.byKey(k));
      for (final ms in [16, 80, 200]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(identical(tester.element(find.byType(InformEventPart1Step)), step1Elem), isTrue);
        expect(find.descendant(of: switcherFinder, matching: find.byType(InformEventPart1Step)), findsOneWidget);
        expectSettledSharedAxis();
        for (var i = 0; i < part1Keys.length; i++) {
          final r = tester.getRect(find.byKey(part1Keys[i]));
          expect((r.top - initialPart1Rects[i].top).abs(), lessThan(0.01));
          expect((r.height - initialPart1Rects[i].height).abs(), lessThan(0.01));
          expect((r.width - initialPart1Rects[i].width).abs(), lessThan(0.01));
        }
      }
    }

    await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
    await tester.pumpAndSettle();

    final step2Elem = tester.element(find.byType(InformEventPart2Step));
    final titleElem = tester.element(find.byKey(const Key('inform_event_title_input')));
    final gpsRectBefore = tester.getRect(find.byKey(const Key('inform_loc_gps_btn')));
    final manualRectBefore = tester.getRect(find.byKey(const Key('inform_loc_manual_btn')));

    await tester.tap(find.byKey(const Key('inform_loc_gps_btn')));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();

    expect(identical(tester.element(find.byType(InformEventPart2Step)), step2Elem), isTrue);
    expect(identical(tester.element(find.byKey(const Key('inform_event_title_input'))), titleElem), isTrue);
    expectSettledSharedAxis();
    expect((tester.getRect(find.byKey(const Key('inform_loc_gps_btn'))).height - gpsRectBefore.height).abs(), lessThan(0.01));
    expect((tester.getRect(find.byKey(const Key('inform_loc_manual_btn'))).top - manualRectBefore.top).abs(), lessThan(0.01));

    await tester.tap(find.byKey(const Key('inform_voice_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Lampirkan Catatan Suara'));
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('inform_voice_preview_box')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('inform_voice_remove_btn')));
    await tester.tap(find.byKey(const Key('inform_voice_remove_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('inform_voice_preview_box')), findsNothing);
  });
}
