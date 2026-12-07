import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map/map_eta_display.dart';
import 'package:commencys/screens/map/map_screen_body.dart';
import 'package:commencys/screens/map/routing/participant_route_preview_helper.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/profile/commensys_avatar.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_actions.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AuthSessionService _viewerSession(ApiClient api) {
  final svc = AuthSessionService(api: api, inMemoryOnly: true);
  svc.sessionNotifier.value = const AuthSession(
    userId: 'usr_viewer_b', username: 'viewerb', displayName: 'Viewer B',
    role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok-b',
  );
  return svc;
}

const _seedVols = [
  {'user_id': 'usr_reinathan_ezkhiel', 'display_name': 'Reinathan Ezkhiel', 'username': 'reinathan.ezkhiel', 'latitude': -6.3612, 'longitude': 106.8235, 'is_online': true},
  {'user_id': 'usr_vol_nadia_kusuma', 'display_name': 'Nadia Kusuma', 'username': 'nadia.kusuma', 'latitude': -6.3738, 'longitude': 106.8142, 'is_online': true},
  {'user_id': 'usr_vol_bima_pratama', 'display_name': 'Bima Pratama', 'username': 'bima.pratama', 'latitude': -6.3629, 'longitude': 106.8115, 'is_online': true},
  {'user_id': 'usr_vol_tari_wulandari', 'display_name': 'Tari Wulandari', 'username': 'tari.wulandari', 'latitude': -6.3754, 'longitude': 106.8268, 'is_online': true},
  {'user_id': 'usr_vol_rafiandra_putra', 'display_name': 'Rafiandra Putra', 'username': 'rafiandra.putra', 'latitude': -6.3578, 'longitude': 106.8295, 'is_online': true},
];

void main() {
  test('resolveSpectrumColorForParticipant generates N distinct non-hardcoded spectrum colors', () {
    final colors = List<Color>.generate(
      12,
      (i) => resolveSpectrumColorForParticipant(userId: 'usr_$i', eventId: 'LAI1904HE', slotIndex: i, totalCount: 12),
    );
    expect(colors.toSet().length, 12);
    for (final c in colors) {
      final hsl = HSLColor.fromColor(c);
      expect(hsl.saturation, greaterThanOrEqualTo(0.70));
      expect(hsl.lightness, inInclusiveRange(0.38, 0.56));
    }
  });

  testWidgets('Focusing Hendra event animates 5 spectrum participant snakes, enlarges pins, & keeps personal route working', (tester) async {
    final mockHttp = MockClient((req) async {
      if (req.url.path == '/api/incidents/LAI1904HE/participants') {
        return http.Response(jsonEncode({'event_id': 'LAI1904HE', 'volunteers': _seedVols}), 200);
      }
      if (req.url.path == '/api/routes') {
        final fLat = double.parse(req.url.queryParameters['from_lat']!);
        final fLng = double.parse(req.url.queryParameters['from_lng']!);
        final midLat = (fLat + -6.3688) / 2 + 0.0012;
        final midLng = (fLng + 106.8209) / 2 - 0.001;
        return http.Response(jsonEncode({
          'source': 'osrm', 'profile': req.url.queryParameters['profile'] ?? 'motorcycle',
          'estimate_only': false, 'arrived': false, 'distance_m': 1100, 'eta_s': 260,
          'routes': [{'index': 0, 'distance_m': 1100, 'eta_s': 260, 'points': [[fLat, fLng], [midLat, midLng], [-6.3688, 106.8209]]}],
        }), 200);
      }
      return http.Response('{}', 200);
    });
    final api = ApiClient(client: mockHttp);
    final mapCtrl = MapController();
    final focused = Incident(
      id: 'LAI1904HE', title: 'Dahan Pohon Menjuntai', description: 'Ranting menyentuh kabel.', category: 'other',
      urgency: 'P4', status: 'accepted', latitude: -6.3688, longitude: 106.8209, createdAt: DateTime.utc(2026, 11, 19),
      reporterRef: 'usr_seed_he', reporterName: 'Hendra Wijaya', acceptedBy: 'usr_reinathan_ezkhiel',
      acceptedVolunteers: _seedVols.map((e) => e['user_id'] as String).toList(),
    );
    final unfocused = Incident(
      id: 'INC-OTHER-2', title: 'Lampu Jalan Mati', description: 'Gelap di tikungan.', category: 'other',
      urgency: 'P3', status: 'broadcast', latitude: -6.3640, longitude: 106.8170, createdAt: DateTime.utc(2026, 11, 19),
      reporterRef: 'usr_rep_2', reporterName: 'Siti Aminah',
    );

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MapScreenBody(
      access: LocationAccess.denied, position: null, error: null, loading: false, tileFailed: false,
      mapController: mapCtrl, api: api, authSession: _viewerSession(api), fallbackIncidents: [focused, unfocused],
      onOpenIncidentDetail: (_) {}, onOpenSettings: () {}, onActivateLocation: () {}, onTileError: () {},
    ))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final midPolys = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines;
    expect(midPolys.length, 5);
    expect(midPolys.map((p) => p.color).toSet().length, 5);
    expect(midPolys.any((p) => p.points.last.latitude != -6.3688), isTrue);

    await tester.pumpAndSettle();
    final settledPolys = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines;
    expect(settledPolys.length, 5);
    expect(settledPolys.every((p) => (p.points.last.latitude - (-6.3688)).abs() < 0.0002), isTrue);

    for (final v in _seedVols) {
      final avatarFinder = find.descendant(
        of: find.byKey(Key('map_participant_avatar_${v['user_id']}')),
        matching: find.byType(CommensysAvatar),
      );
      expect(tester.widget<CommensysAvatar>(avatarFinder).size, 46.0);
    }

    expect(tester.getSize(find.byKey(const Key('map_incident_circle_LAI1904HE'))).width, 54.0);
    expect(tester.getSize(find.byKey(const Key('map_incident_circle_INC-OTHER-2'))).width, 38.0);
    final focusedBadge = tester.widget<CommensysAvatar>(find.descendant(of: find.byKey(const Key('map_incident_poster_avatar_LAI1904HE')), matching: find.byType(CommensysAvatar)));
    final unfocusedBadge = tester.widget<CommensysAvatar>(find.descendant(of: find.byKey(const Key('map_incident_poster_avatar_INC-OTHER-2')), matching: find.byType(CommensysAvatar)));
    expect(focusedBadge.size, 24.0);
    expect(unfocusedBadge.size, 16.0);
    expect(mapCtrl.camera.zoom, lessThanOrEqualTo(15.2));

    await tester.tap(find.byKey(const Key('map_mode_car_btn')));
    await tester.pumpAndSettle();
    expect(MapEtaDisplay.kNumberFontSize, 48.0);
    expect(MapEtaDisplay.kUnitFontSize, 28.0);
    // Selecting transport mode clears other event-takers' avatars & routes, keeping ONLY user's route + focused event + dimmed other events
    final withOwnPolys = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines;
    expect(withOwnPolys.length, 1);
    expect(withOwnPolys.last.color, AppTokens.navyCanvasMid);
    for (final v in _seedVols) {
      expect(find.byKey(Key('map_participant_avatar_${v['user_id']}')), findsNothing);
    }
    expect(find.byKey(const Key('map_incident_circle_LAI1904HE')), findsOneWidget);
    expect(find.byKey(const Key('map_incident_circle_INC-OTHER-2')), findsOneWidget);
    final dimmedOther = tester.widget<Opacity>(find.byKey(const Key('map_unfocused_incident_opacity_INC-OTHER-2')));
    expect(dimmedOther.opacity, closeTo(0.30, 0.02));

    // Rapid tapping Walk -> Motor -> Car resolves real OSRM geometry without stalling on straight line
    await tester.tap(find.byKey(const Key('map_mode_walk_btn')));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tap(find.byKey(const Key('map_mode_motor_btn')));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tap(find.byKey(const Key('map_mode_car_btn')));
    await tester.pumpAndSettle();
    final rapidPolys = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines;
    expect(rapidPolys.length, 1);
    expect(rapidPolys.last.color, AppTokens.navyCanvasMid);
    expect(rapidPolys.last.points.length, greaterThanOrEqualTo(3));

    // Untapping transport mode restores all 5 participant avatars & snakes
    await tester.tap(find.byKey(const Key('map_mode_car_btn')));
    await tester.pumpAndSettle();
    final afterUntap = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines;
    expect(afterUntap.length, 5);
    for (final v in _seedVols) {
      expect(find.byKey(Key('map_participant_avatar_${v['user_id']}')), findsOneWidget);
    }
  });

  testWidgets('Taken event hides Aktifkan izin lokasi & ResponderTrackingBanner, removes display-name boxes, & keeps non-focused events dimmed', (tester) async {
    final mockHttp = MockClient((req) async {
      if (req.url.path == '/api/incidents/LAI1904HE/participants') {
        return http.Response(jsonEncode({'event_id': 'LAI1904HE', 'volunteers': _seedVols}), 200);
      }
      if (req.url.path == '/api/routes') {
        return http.Response(jsonEncode({
          'source': 'osrm', 'profile': 'foot', 'estimate_only': false, 'arrived': false, 'distance_m': 400, 'eta_s': 240,
          'routes': [{'index': 0, 'distance_m': 400, 'eta_s': 240, 'points': [[-6.3612, 106.8235], [-6.3650, 106.8220], [-6.3688, 106.8209]]}],
        }), 200);
      }
      return http.Response('{}', 200);
    });
    final api = ApiClient(client: mockHttp);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        userId: 'usr_reinathan_ezkhiel', username: 'reinathan', displayName: 'Reinathan Ezkhiel',
        role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok-r',
      );
    final mapCtrl = MapController();
    final taken = Incident(
      id: 'LAI1904HE', title: 'Dahan Pohon Menjuntai', description: 'Ranting menyentuh kabel.', category: 'other',
      urgency: 'P4', status: 'accepted', latitude: -6.3688, longitude: 106.8209, createdAt: DateTime.utc(2026, 11, 19),
      reporterRef: 'usr_seed_he', reporterName: 'Hendra Wijaya', acceptedBy: 'usr_reinathan_ezkhiel',
      acceptedVolunteers: _seedVols.map((e) => e['user_id'] as String).toList(),
    );
    final other = Incident(
      id: 'INC-OTHER-3', title: 'Pipa Bocor', description: 'Genangan air.', category: 'facility',
      urgency: 'P3', status: 'broadcast', latitude: -6.3630, longitude: 106.8160, createdAt: DateTime.utc(2026, 11, 19),
      reporterRef: 'usr_rep_3', reporterName: 'Budi',
    );

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MapScreenBody(
      access: LocationAccess.denied, position: null, error: null, loading: false, tileFailed: false,
      mapController: mapCtrl, api: api, authSession: auth, fallbackIncidents: [taken, other],
      onOpenIncidentDetail: (_) {}, onOpenSettings: () {}, onActivateLocation: () {}, onTileError: () {},
    ))));
    await tester.pumpAndSettle();

    expect(find.text('Aktifkan izin lokasi'), findsNothing);
    expect(find.textContaining('menuju lokasi'), findsNothing);
    expect(find.text('Reinathan Ezkhiel'), findsNothing);
    expect(find.byKey(const Key('map_incident_circle_LAI1904HE')), findsOneWidget);
    expect(find.byKey(const Key('map_incident_circle_INC-OTHER-3')), findsOneWidget);
    final otherOp = tester.widget<Opacity>(find.byKey(const Key('map_unfocused_incident_opacity_INC-OTHER-3')));
    expect(otherOp.opacity, closeTo(0.30, 0.02));
  });

  testWidgets('HomeTicketDetailActions enables Ambil below 10 participants and renders red Arial warning at 10', (tester) async {
    final inc5 = Incident(
      id: 'LAI1904HE', title: 'Dahan Pohon', description: 'Ranting', category: 'other', urgency: 'P4',
      status: 'accepted', latitude: -6.3688, longitude: 106.8209, createdAt: DateTime.utc(2026, 11, 19),
      reporterRef: 'usr_seed_he', acceptedBy: 'u1', acceptedVolunteers: const ['u1', 'u2', 'u3', 'u4', 'u5'],
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailActions(
      entry: HomeTicketEntry(incident: inc5), userRole: 'volunteer', currentUserId: 'usr_sixth',
      isBusy: false, onDecision: (_) async {},
    ))));
    expect(tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_take_btn'))).onPressed, isNotNull);
    expect(find.byKey(const Key('home_ticket_detail_max_participants_warning')), findsNothing);

    final tenIds = {for (var i = 1; i <= 10; i++) 'u$i'};
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailActions(
      entry: HomeTicketEntry(incident: inc5), userRole: 'volunteer', currentUserId: 'usr_eleventh',
      isBusy: false, acceptedUserIds: tenIds, onDecision: (_) async {},
    ))));
    expect(tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_take_btn'))).onPressed, isNull);
    final warn = tester.widget<Text>(find.byKey(const Key('home_ticket_detail_max_participants_warning')));
    expect(warn.data, 'Maks Partisipan suatu kejadian tercapai (10)');
    expect(warn.style?.fontFamily, 'Arial');
    expect(warn.style?.fontWeight, FontWeight.w400);
    expect(warn.style?.color, const Color(0xFFDC2626));
  });
}
