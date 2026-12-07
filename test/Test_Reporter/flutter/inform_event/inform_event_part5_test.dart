import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/widgets/survey/survey_bottom_progress_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

void main() {
  testWidgets(
    'Homepage Segment 1 Inform an Event launches horizontal 2-part buffer dialog across mobile/tablet/desktop and submits via unified pipeline',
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
        await liveLoc.setManualPoint(const LatLng(-6.3672, 106.8284));
        final coh = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc);

        await tester.pumpWidget(
          MaterialApp(
            home: SosScreen(api: api, authSession: auth, liveLocation: liveLoc, coherence: coh),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull, reason: 'initial SosScreen');

        final greetingRect = tester.getRect(find.byKey(const Key('home_profile_greeting_card')));
        final informBox = find.byKey(const Key('home_inform_event_box'));
        expect(informBox, findsOneWidget);
        expect(find.text('Inform an\nEvent', findRichText: true), findsOneWidget);
        expect(find.text('Laporkan kejadian atau kirim sinyal SOS P1 darurat'), findsNothing);
        expect(find.text('Buka'), findsNothing);
        expect(find.byIcon(Icons.chevron_right_rounded).evaluate().length, greaterThanOrEqualTo(1));
        expect(find.descendant(of: informBox, matching: find.byIcon(Icons.chevron_right_rounded)), findsOneWidget);
        final informRect = tester.getRect(informBox);
        expect(informRect.top, greaterThan(greetingRect.bottom));
        expect(informRect.height, greaterThanOrEqualTo(44.0));

        await tester.tap(informBox);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byKey(const ValueKey('inform_event_step_0')), findsOneWidget);
        expect(find.text('Tahap 1 dari 2'), findsNothing);
        expect(find.text('Inform an Event'), findsNothing);
        expect(find.descendant(of: find.byType(SurveyTimelineHeader), matching: find.text('1')), findsNothing);
        expect(find.descendant(of: find.byType(SurveyTimelineHeader), matching: find.text('2')), findsNothing);
        expect(find.descendant(of: find.byType(SurveyTimelineHeader), matching: find.text('3')), findsNothing);
        expect(find.text('Laporan Biasa'), findsNothing);
        expect(find.text('Darurat'), findsOneWidget);
        expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'step 0 open');
        expect(find.textContaining('\u2014', findRichText: true), findsNothing);

        await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
        await tester.pump();
        expect(find.text('Pilih kategori kejadian terlebih dahulu.'), findsOneWidget);

        await tester.tap(find.byKey(const Key('inform_cat_Kebakaran')));
        await tester.pump();
        expect(find.text('Pilih kategori kejadian terlebih dahulu.'), findsNothing);

        await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const ValueKey('inform_event_step_1')), findsOneWidget);
        expect(find.text('Kirim Event'), findsOneWidget);
        expect(find.text('Set Emergency'), findsNothing);
        expect(find.text('Tahap 2 dari 2'), findsNothing);
        expect(find.text('Deskripsi'), findsOneWidget);
        expect(find.text('Lokasi'), findsOneWidget);
        expect(find.text('Koordinat'), findsNothing);
        expect(find.text('Auto'), findsOneWidget);
        expect(find.text('Manual'), findsOneWidget);
        expect(find.text('Kamera'), findsOneWidget);
        expect(find.byIcon(Icons.near_me_rounded), findsOneWidget);
        expect(find.byIcon(Icons.place_rounded), findsOneWidget);
        expect(find.byIcon(Icons.photo_camera_rounded), findsOneWidget);
        final locField = tester.widget<TextField>(find.byKey(const Key('inform_location_input')));
        expect(locField.controller?.text, contains('Jl. Prof. Dr. Sudjono D. Pusponegoro'));
        expect(locField.controller?.text.contains('-6.36'), isFalse);
        expect(find.byKey(const Key('inform_location_verified_icon')), findsOneWidget);
        expect(tester.widget<Text>(find.text('Auto')).style?.fontWeight, FontWeight.w700);
        expect(tester.widget<Text>(find.text('Manual')).style?.fontWeight, FontWeight.w700);
        expect(tester.widget<Text>(find.text('Kamera')).style?.fontWeight, FontWeight.w700);
        expect(find.textContaining('(MANUAL)'), findsNothing);
        expect(find.textContaining('(GPS)'), findsNothing);
        expect(tester.takeException(), isNull, reason: 'step 1 open');

        await tester.tap(find.byKey(const Key('inform_loc_gps_btn')));
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(find.text('Auto')).style?.color, Colors.white);
        expect(tester.widget<Text>(find.text('Manual')).style?.color, isNot(Colors.white));

        await tester.tap(find.byKey(const Key('inform_event_back_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const ValueKey('inform_event_step_0')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'step 0 open');

        await tester.tap(find.byKey(const Key('inform_mode_sos_btn')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('inform_mode_sos_btn')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('inform_mode_sos_btn')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Set Emergency'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('inform_event_desc_input')), 'Panel listrik lantai 1 berasap');
        await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byKey(const ValueKey('inform_event_step_1')), findsNothing);
        final payload = state['lastPayload'] as Map<String, dynamic>;
        expect(payload['channel'], 'sos');
        expect(payload['quick_sos'], isTrue);
        expect(payload['severity'], 'critical');
        expect(payload['description'], 'Panel listrik lantai 1 berasap');
        expect(coh.recentIncidents.length, 1);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        coh.dispose();
        liveLoc.dispose();
        auth.dispose();
        api.dispose();
      }
    },
  );
}
