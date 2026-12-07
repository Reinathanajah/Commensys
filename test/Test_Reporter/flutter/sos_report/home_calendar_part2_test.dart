import 'dart:convert';

import 'package:commencys/models/assignment_offer.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/sos/sos_screen_controller.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/app_error_logger.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/sos/home/calendar/home_activity_calendar_section.dart';
import 'package:commencys/widgets/sos/home/calendar/home_calendar_day_cell.dart';
import 'package:commencys/widgets/sos/home/calendar/home_calendar_detail_pane.dart';
import 'package:commencys/widgets/sos/home/calendar/home_calendar_grid_pane.dart';
import 'package:commencys/widgets/sos/home/calendar/home_calendar_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

HomeCalendarData _sampleCalendar() {
  return parseHomeCalendarData({
    'total_requests': 1,
    'total_volunteers': 1,
    'dates': {
      '2026-11-15': {
        'has_request': true,
        'has_volunteer': false,
        'items': [
          {
            'id': 'INC-REQ-15',
            'activity_type': 'request_ticket',
            'activity_label': 'Request Ticket',
            'title': 'Keseleo Gerbang Utara',
            'brief_explanation': 'Butuh pertolongan pertama cedera pergelangan kaki.',
            'date_key': '2026-11-15',
            'time_wib': '10:15 WIB',
          },
        ],
      },
      '2026-11-12': {
        'has_request': false,
        'has_volunteer': true,
        'items': [
          {
            'id': 'INC-VOL-12',
            'activity_type': 'volunteer_ticket',
            'activity_label': 'Volunteer Ticket',
            'title': 'Evakuasi Sepeda Motor',
            'brief_explanation': 'Membantu evakuasi ringan di depan klinik kampus.',
            'date_key': '2026-11-12',
            'time_wib': '16:40 WIB',
          },
        ],
      },
    },
  });
}

void main() {
  final fixedClock = DateTime.utc(2026, 11, 18, 5, 0); // 12:00 WIB on 18 Nov 2026

  testWidgets('HomeActivityCalendarSection renders counters, month-only picker, sliding underline, square legend, & dashed empty state', (tester) async {
    HomeCalendarItem? tapped;
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0A1938),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: HomeActivityCalendarSection(
              data: _sampleCalendar(),
              clockNow: fixedClock,
              onRefresh: () {},
              onItemTap: (item) => tapped = item,
            ),
          ),
        ),
      ),
    );

    final gridRect = tester.getRect(find.byType(HomeCalendarGridPane));
    final detailRect = tester.getRect(find.byType(HomeCalendarDetailPane));
    expect(gridRect.right, lessThanOrEqualTo(detailRect.left + 1));

    expect(find.byKey(const Key('home_calendar_refresh_btn')), findsNothing);
    expect(find.text('1 Report'), findsOneWidget);
    expect(find.text('1 Volunteer'), findsOneWidget);
    final repRect = tester.getRect(find.byKey(const Key('home_calendar_report_counter')));
    final volRect = tester.getRect(find.byKey(const Key('home_calendar_volunteer_counter')));
    expect(repRect.bottom, lessThanOrEqualTo(volRect.top));

    expect(find.text('November'), findsOneWidget);
    expect(find.text('November 2026'), findsNothing);
    expect(find.text('18 November 2026'), findsOneWidget);
    expect(find.textContaining('Tiket', findRichText: true), findsNothing);

    final reqLegRect = tester.getRect(find.byKey(const Key('home_calendar_legend_request')));
    final volLegRect = tester.getRect(find.byKey(const Key('home_calendar_legend_volunteer')));
    expect(reqLegRect.bottom, lessThanOrEqualTo(volLegRect.top));
    expect(find.descendant(of: find.byType(CalendarLegendSquare), matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).shape == BoxShape.circle)), findsNothing);

    final selBarToday = tester.widget<AnimatedContainer>(find.byKey(const Key('home_calendar_selection_bar')));
    expect((selBarToday.decoration! as BoxDecoration).color, Colors.black);
    final selPosBefore = tester.widget<AnimatedPositioned>(find.byKey(const Key('home_calendar_selection_underline')));

    expect(find.byKey(const Key('home_calendar_req_underline_2026-11-15')), findsOneWidget);
    expect(find.byKey(const Key('home_calendar_vol_underline_2026-11-12')), findsOneWidget);

    await tester.tap(find.byKey(const Key('home_calendar_day_2026-11-15')));
    await tester.pumpAndSettle();
    final selBarOther = tester.widget<AnimatedContainer>(find.byKey(const Key('home_calendar_selection_bar')));
    expect((selBarOther.decoration! as BoxDecoration).color, AppTokens.royalBlueAccent);
    final selPosAfter = tester.widget<AnimatedPositioned>(find.byKey(const Key('home_calendar_selection_underline')));
    expect(selPosAfter.left, isNot(selPosBefore.left));

    expect(find.text('15 November 2026'), findsOneWidget);
    expect(find.byKey(const Key('home_calendar_empty_dashed_box')), findsNothing);
    expect(find.text('Me-Request pada Keseleo Gerbang Utara'), findsOneWidget);
    expect(find.textContaining('cedera pergelangan kaki'), findsOneWidget);
    expect(find.text('10:15'), findsOneWidget);
    expect(find.textContaining('wib'), findsNothing);

    await tester.tap(find.text('Me-Request pada Keseleo Gerbang Utara'));
    expect(tapped?.id, 'INC-REQ-15');

    await tester.tap(find.byKey(const Key('home_calendar_day_2026-11-12')));
    await tester.pumpAndSettle();
    expect(find.text('12 November 2026'), findsOneWidget);
    expect(find.text('Volunteering pada Evakuasi Sepeda Motor'), findsOneWidget);

    await tester.tap(find.byKey(const Key('home_calendar_day_2026-11-10')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_calendar_empty_dashed_box')), findsOneWidget);
    final emptyText = tester.widget<Text>(find.text('Tidak ada aktivitas tiket pada tanggal ini.'));
    expect(emptyText.style?.fontWeight, FontWeight.w400);
  });

  testWidgets('HomeActivityCalendarSection enforces 1-year month-only window & surfaces error retry', (tester) async {
    var retried = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HomeActivityCalendarSection(
              data: const HomeCalendarData(errorMessage: 'Gagal memuat riwayat kalender.'),
              clockNow: fixedClock,
              onRefresh: () => retried++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('November'), findsOneWidget);
    final nextBtn = tester.widget<IconButton>(find.byKey(const Key('home_calendar_next_btn')));
    expect(nextBtn.onPressed, isNull);

    for (var i = 0; i < 11; i++) {
      await tester.tap(find.byKey(const Key('home_calendar_prev_btn')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Desember'), findsOneWidget);
    final prevAtFloor = tester.widget<IconButton>(find.byKey(const Key('home_calendar_prev_btn')));
    expect(prevAtFloor.onPressed, isNull);

    await tester.tap(find.text('Coba lagi'));
    expect(retried, 1);
  });

  test('mergeHomeCalendarData keeps persisted server items and injects live local request & volunteer tickets', () {
    final session = AuthSession(
      accessToken: 'tok', userId: 'usr-cal-1', username: 'wahib', displayName: 'Wahib',
      phone: '+628111', email: 'w@commensys.local', role: 'reporter', roleOrDefault: 'reporter',
      verified: true, createdAt: fixedClock.toIso8601String(),
    );
    final liveInc = Incident(
      id: 'FAS1827RE', title: 'Lampu Jalan Mati', description: 'Perbaikan segera.',
      category: 'facility', urgency: 'P3', status: 'broadcast', latitude: -6.36, longitude: 106.82,
      createdAt: DateTime.utc(2026, 11, 18, 17, 9), reporterName: 'Wahib', reporterRef: 'usr-cal-1',
    );
    final local = buildFallbackCalendarData(session, [liveInc], const <AssignmentOffer>[], now: DateTime.utc(2026, 11, 19, 2, 0));
    final merged = mergeHomeCalendarData(_sampleCalendar(), local);
    expect(merged.totalRequests, 2);
    expect(merged.totalVolunteers, 1);
    expect(merged.daysByDate[toDateKeyFromUtc(liveInc.createdAt)]?.hasRequest, isTrue);
    expect(merged.daysByDate['2026-11-15']?.hasRequest, isTrue);
    expect(merged.daysByDate['2026-11-12']?.hasVolunteer, isTrue);
  });

  test('SosScreenController syncs homeCalendar immediately when coherence records Request or Volunteer incident', () async {
    final state = <String, dynamic>{};
    final api = buildStatefulFakeApi(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
    final session = auth.currentSession!;
    final loc = FakeLocationService();
    final liveLoc = LiveLocationController(locationService: loc, api: api, authSession: auth, enablePositionStream: false);
    final coh = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc);
    final ctrl = SosScreenController(api: api, authSession: auth, liveLocation: liveLoc, coherence: coh);
    addTearDown(() { ctrl.dispose(); coh.dispose(); liveLoc.dispose(); auth.dispose(); api.dispose(); });

    await Future<void>.delayed(Duration.zero);
    expect(ctrl.homeCalendar.totalRequests, 0);

    final reqInc = Incident(
      id: 'FAS1827WA', title: 'Lampu Jalan Rusak', description: 'Perbaikan segera.',
      category: 'facility', urgency: 'P3', status: 'broadcast', latitude: -6.36, longitude: 106.82,
      createdAt: DateTime.utc(2026, 11, 18, 18, 0), reporterName: 'Wahib', reporterRef: session.userId,
    );
    coh.recordLocalIncident(reqInc);
    expect(ctrl.homeCalendar.totalRequests, 1);
    expect(ctrl.homeCalendar.daysByDate[toDateKeyFromUtc(reqInc.createdAt)]?.hasRequest, isTrue);

    final volInc = Incident(
      id: 'MED4412RE', title: 'Pertolongan Cedera', description: 'Menuju titik pasien.',
      category: 'medical', urgency: 'P2', status: 'accepted', latitude: -6.36, longitude: 106.82,
      createdAt: DateTime.utc(2026, 11, 18, 19, 0), reporterName: 'Reinathan', reporterRef: 'usr_other',
      acceptedBy: session.userId, acceptedVolunteers: [session.userId],
    );
    coh.recordLocalIncident(volInc);
    expect(ctrl.homeCalendar.totalRequests, 1);
    expect(ctrl.homeCalendar.totalVolunteers, 1);
    expect(ctrl.homeCalendar.daysByDate[toDateKeyFromUtc(volInc.createdAt)]?.hasVolunteer, isTrue);
  });

  test('reloadHomeCalendar clears loading, logs error, and still triggers reloadHomeStats on 503 ("Page SOS 0" guard)', () async {
    clearHandledErrorLogForTests();
    final paths = <String>[];
    final api = ApiClient(client: MockClient((req) async {
      paths.add(req.url.path);
      if (req.url.path == '/api/auth/login') {
        return http.Response(jsonEncode({
          'access_token': 'tok-sos0', 'token_type': 'bearer',
          'user': {'id': 'u-sos0', 'username': 'wargasos', 'display_name': 'Warga SOS', 'role': 'reporter', 'verified': true},
        }), 200);
      }
      if (req.url.path == '/api/auth/me/calendar') {
        return http.Response(jsonEncode({'detail': 'Database calendar sibuk'}), 503);
      }
      if (req.url.path == '/api/auth/me/stats') {
        return http.Response(jsonEncode({'total_activities': 0, 'current_month_incidents': 0, 'months': const []}), 200);
      }
      return http.Response('{}', 200);
    }));
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wargasos', password: 'Password1!');
    final loc = FakeLocationService();
    final liveLoc = LiveLocationController(locationService: loc, api: api, authSession: auth, enablePositionStream: false);
    final coh = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc);
    final ctrl = SosScreenController(api: api, authSession: auth, liveLocation: liveLoc, coherence: coh);
    addTearDown(() { ctrl.dispose(); coh.dispose(); liveLoc.dispose(); auth.dispose(); api.dispose(); });

    await Future<void>.delayed(Duration.zero);
    await ctrl.refreshHomeCalendar();
    expect(paths, contains('/api/auth/me/calendar'));
    expect(paths, contains('/api/auth/me/stats'));
    expect(ctrl.homeCalendar.isLoading, isFalse);
    expect(ctrl.homeCalendar.errorMessage, isNotNull);
    expect(recentHandledErrors.any((e) => e.area == 'SosCalendar'), isTrue);
  });
}
