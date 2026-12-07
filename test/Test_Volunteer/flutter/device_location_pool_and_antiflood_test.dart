import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location/device_identity_helper.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/shell/app_shell_services.dart';

class _FakeLocService extends LocationService {
  @override
  Future<LocationAccess> checkAccess() async => LocationAccess.ready;

  @override
  Future<Position> currentPosition() async => Position(
        longitude: 106.8270,
        latitude: -6.3650,
        timestamp: DateTime.now(),
        accuracy: 7.0,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 45,
        headingAccuracy: 0,
        speed: 5.5,
        speedAccuracy: 0,
      );
}

void main() {
  test('LiveLocationController attaches device_id, adapts pollInterval from backend, binds active event & coalesces flood', () async {
    DeviceIdentityHelper.resetForTest();
    final locationPosts = <Map<String, dynamic>>[];
    final heartbeatPosts = <Map<String, dynamic>>[];

    final client = MockClient((req) async {
      if (req.url.path == '/api/presence/location') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        locationPosts.add(body);
        final hint = body['incident_id'] == 'inc-active-9' ? 4 : 25;
        return http.Response(
          jsonEncode({
            'user_id': 'vol-1',
            'incident_id': body['incident_id'],
            'next_poll_after_s': hint,
            'tracking_advice': {'next_poll_after_s': hint, 'tracking_mode': body['incident_id'] != null ? 'active_approach' : 'idle'},
          }),
          200,
        );
      }
      if (req.url.path == '/api/presence/heartbeat') {
        heartbeatPosts.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response('{"status":"ok","next_poll_after_s":25}', 200);
      }
      if (req.url.path == '/api/presence/users') return http.Response('[]', 200);
      return http.Response('{}', 200);
    });

    final api = ApiClient(client: client);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    auth.sessionNotifier.value = const AuthSession(
      userId: 'vol-1',
      username: 'vol1',
      displayName: 'Relawan 1',
      role: 'volunteer',
      roleOrDefault: 'volunteer',
      verified: true,
      accessToken: 'tok-v1',
    );
    final ctrl = LiveLocationController(
      locationService: _FakeLocService(),
      api: api,
      authSession: auth,
      enablePositionStream: false,
    );

    await ctrl.acquireInitialPosition();
    expect(locationPosts.length, 1);
    final firstDevId = locationPosts.first['device_id'] as String?;
    expect(firstDevId, isNotNull);
    expect(firstDevId, startsWith('dev_'));
    expect(locationPosts.first['device_platform'], isNotEmpty);
    expect(ctrl.pollInterval, const Duration(seconds: 25));

    // Stationary rapid retry without force is shielded from flooding server
    await ctrl.syncPresenceNow(force: false);
    expect(locationPosts.length, 1);

    // Binding active taken event forces immediate bind sync with matching stable device_id and shifts interval to 4s
    ctrl.bindActiveEvent('inc-active-9');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(locationPosts.length, 2);
    expect(locationPosts.last['incident_id'], 'inc-active-9');
    expect(locationPosts.last['device_id'], firstDevId);
    expect(ctrl.pollInterval, const Duration(seconds: 4));

    // Manual small move > 4m sends new location cleanly, while unbinding returns idle interval
    await ctrl.setManualPoint(const LatLng(-6.3640, 106.8270));
    expect(locationPosts.length, 3);
    ctrl.bindActiveEvent(null);
    expect(ctrl.pollInterval, const Duration(seconds: 12));

    ctrl.dispose();
    auth.dispose();
    api.dispose();
  });

  test('AppShellServices binds volunteer taken event for 4s location polling even when reporter ticket also exists', () async {
    DeviceIdentityHelper.resetForTest();
    final postedIncIds = <String?>[];
    final client = MockClient((req) async {
      if (req.url.path == '/api/presence/location') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        postedIncIds.add(body['incident_id'] as String?);
        return http.Response('{"next_poll_after_s":4}', 200);
      }
      if (req.url.path.startsWith('/api/incidents/')) return http.Response('{}', 200);
      if (req.url.path == '/api/users/relations') return http.Response('{"muted_users":[],"blocked_users":[],"blocked_by_users":[],"version":1}', 200);
      return http.Response('[]', 200);
    });
    final api = ApiClient(client: client);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        userId: 'vol-2', username: 'vol2', displayName: 'Relawan Dua',
        role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok-v2',
      );
    final sock = CoordinationSocket(url: 'ws://127.0.0.1:8000/ws/alerts');
    final loc = LiveLocationController(locationService: _FakeLocService(), api: api, authSession: auth, enablePositionStream: false);
    final services = AppShellServices(api: api, socket: sock, authSession: auth, location: _FakeLocService(), liveLocation: loc);

    await loc.acquireInitialPosition();
    final ownReported = Incident(
      id: 'inc-own-rep', title: 'Laporan Sendiri', description: 'Diterima pihak lain', category: 'medical',
      urgency: 'P2', status: 'accepted', latitude: -6.36, longitude: 106.82,
      createdAt: DateTime.utc(2026, 11, 21, 9), reporterRef: 'vol-2', acceptedBy: 'vol-other',
    );
    final takenByMe = Incident(
      id: 'inc-taken-vol', title: 'Tugas Diambil Relawan', description: 'Menuju lokasi', category: 'fire',
      urgency: 'P1', status: 'accepted', latitude: -6.365, longitude: 106.827,
      createdAt: DateTime.utc(2026, 11, 21, 10), reporterRef: 'rep-x', acceptedBy: 'vol-2', acceptedVolunteers: const ['vol-2'],
    );

    services.coherence.recordLocalIncident(ownReported);
    services.coherence.recordLocalIncident(takenByMe);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(loc.activeEventId, 'inc-taken-vol');
    expect(loc.pollInterval, const Duration(seconds: 4));
    expect(postedIncIds.last, 'inc-taken-vol');

    services.dispose();
  });
}
