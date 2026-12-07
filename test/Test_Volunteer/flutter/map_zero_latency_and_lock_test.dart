import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map/map_eta_display.dart';
import 'package:commencys/screens/map/map_screen_body.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/widgets/alerts/lapis_legit_stripes.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';

AuthSessionService _fakeVolunteerSession(ApiClient api) {
  final svc = AuthSessionService(api: api, inMemoryOnly: true);
  svc.sessionNotifier.value = const AuthSession(
    userId: 'vol-1',
    username: 'relawan1',
    displayName: 'Budi Relawan',
    role: 'volunteer',
    roleOrDefault: 'volunteer',
    verified: true,
    accessToken: 'tok-vol-1',
  );
  return svc;
}

Incident _inc(String id, {String status = 'broadcast', String? acceptedBy, String urgency = 'P1'}) => Incident(
      id: id,
      title: 'Kejadian $id',
      description: 'Deskripsi kejadian $id',
      category: 'medical',
      urgency: urgency,
      status: status,
      latitude: -6.355,
      longitude: 106.835,
      createdAt: DateTime.utc(2026, 11, 20, 10),
      reporterRef: 'rep-1',
      reporterName: 'Warga $id',
      acceptedBy: acceptedBy,
      acceptedVolunteers: acceptedBy == null ? const [] : <String>[acceptedBy],
    );

void main() {
  testWidgets('MapEtaDisplay formats h/j/m, 150-200% bold digits, zero glow, AA threshold colors', (tester) async {
    Future<List<TextSpan>> pumpEta(double etaS) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MapEtaDisplay(etaS: etaS))));
      final text = tester.widget<Text>(find.byKey(const Key('map_eta_display')));
      final root = text.textSpan! as TextSpan;
      return root.children!.whereType<TextSpan>().toList();
    }

    var spans = await pumpEta(18 * 60);
    expect(spans.map((s) => s.text).join(), '18m');
    expect(spans[0].style!.color, MapEtaDisplay.kFastGreen);
    expect(spans[0].style!.fontSize! / spans[1].style!.fontSize!, inInclusiveRange(1.5, 2.0));
    expect(spans[0].style!.shadows, isNull);
    expect(spans[1].style!.color, Colors.white);
    expect(spans[1].style!.fontWeight, FontWeight.w800);

    spans = await pumpEta(45 * 60);
    expect(spans.map((s) => s.text).join(), '45m');
    expect(spans[0].style!.color, MapEtaDisplay.kMediumOrange);

    spans = await pumpEta(75 * 60);
    expect(spans.map((s) => s.text).join(), '1j 15m');
    expect(spans[0].style!.color, MapEtaDisplay.kSlowRed);
    expect(spans[1].style!.color, Colors.white);
    expect(spans[3].style!.color, MapEtaDisplay.kSlowRed);

    spans = await pumpEta((27 * 60) * 60);
    expect(spans.map((s) => s.text).join(), '1h 3j');
    expect(spans[0].style!.color, MapEtaDisplay.kSlowRed);
    expect(spans[1].style!.color, Colors.white);
  });

  testWidgets('Parallel 3-mode prefetch enables 0ms switch, volunteer lock hides arrows & draws non-colliding red edges', (tester) async {
    final requestedProfiles = <String>[];
    final mockHttp = MockClient((req) async {
      final profile = req.url.queryParameters['profile'] ?? 'driving';
      requestedProfiles.add(profile);
      final etaByMode = {'foot': 5400.0, 'motorcycle': 900.0, 'driving': 1800.0};
      return http.Response(
        '{"source":"osrm","profile":"$profile","estimate_only":false,"arrived":false,"distance_m":3200,"eta_s":${etaByMode[profile] ?? 1200},"routes":[{"index":0,"distance_m":3200,"eta_s":${etaByMode[profile] ?? 1200},"points":[[-6.36,106.82],[-6.355,106.835]]}]}',
        200,
      );
    });
    final api = ApiClient(client: mockHttp);
    final taken = _inc('inc-lock-1', status: 'accepted', acceptedBy: 'vol-1');
    final other = _inc('inc-open-2', status: 'broadcast');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MapScreenBody(
            access: LocationAccess.denied,
            position: null,
            error: null,
            loading: false,
            tileFailed: false,
            mapController: MapController(),
            api: api,
            authSession: _fakeVolunteerSession(api),
            fallbackIncidents: [taken, other],
            onOpenIncidentDetail: (_) {},
            onOpenSettings: () {},
            onActivateLocation: () {},
            onTileError: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(requestedProfiles.toSet(), {'foot', 'motorcycle', 'driving'});
    final callCountAfterInit = requestedProfiles.length;

    expect(find.byKey(const Key('map_ticket_card_inc-lock-1')), findsOneWidget);
    expect(find.byKey(const Key('map_ticket_card_inc-open-2')), findsNothing);
    expect(find.byKey(const Key('map_carousel_prev_btn')), findsNothing);
    expect(find.byKey(const Key('map_carousel_next_btn')), findsNothing);

    final topPos = tester.widget<Positioned>(find.byKey(const Key('taken_red_stripe_top_inc-lock-1')));
    final botPos = tester.widget<Positioned>(find.byKey(const Key('taken_red_stripe_bottom_inc-lock-1')));
    final rightPos = tester.widget<Positioned>(find.byKey(const Key('taken_red_stripe_right_inc-lock-1')));
    final expectedLeftWidth = resolveLapisLegitStripeKeys(taken).length * kLapisStripeWidth;
    expect(topPos.left, expectedLeftWidth + 2.0);
    expect(botPos.left, expectedLeftWidth + 2.0);
    expect(rightPos.right, 0);

    var etaText = tester.widget<Text>(find.byKey(const Key('map_eta_display'))).textSpan! as TextSpan;
    expect(etaText.toPlainText(), '1j 30m');

    await tester.tap(find.byKey(const Key('map_mode_motor_btn')));
    await tester.pump();
    expect(requestedProfiles.length, callCountAfterInit);
    etaText = tester.widget<Text>(find.byKey(const Key('map_eta_display'))).textSpan! as TextSpan;
    expect(etaText.toPlainText(), '15m');

    await tester.tap(find.byKey(const Key('map_mode_car_btn')));
    await tester.pump();
    expect(requestedProfiles.length, callCountAfterInit);
    etaText = tester.widget<Text>(find.byKey(const Key('map_eta_display'))).textSpan! as TextSpan;
    expect(etaText.toPlainText(), '30m');
  });

  testWidgets('Detail Ambil button is dimmed and untappable while volunteer holds another active event', (tester) async {
    final decisions = <String>[];
    final activeTaken = _inc('inc-taken', status: 'accepted', acceptedBy: 'vol-1');
    final availableOpen = _inc('inc-open', status: 'broadcast');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showHomeTicketDetailDialog(
                ctx,
                entry: HomeTicketEntry(incident: availableOpen),
                userRole: 'volunteer',
                currentUserId: 'vol-1',
                allIncidents: [activeTaken, availableOpen],
                onDecision: (a) async => decisions.add(a),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final btnFinder = find.byKey(const Key('home_ticket_detail_take_btn'));
    expect(btnFinder, findsOneWidget);
    final btn = tester.widget<TextButton>(btnFinder);
    expect(btn.onPressed, isNull);
    final labelText = tester.widget<Text>(find.descendant(of: btnFinder, matching: find.text('Ambil')));
    expect(labelText.style!.color!.a, lessThan(0.5));
    await tester.tap(btnFinder);
    await tester.pump();
    expect(decisions, isEmpty);
  });
}
