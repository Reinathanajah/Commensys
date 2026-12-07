import 'dart:async';
import 'dart:convert';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

class FakeInt04LocationService extends LocationService {
  final StreamController<Position> _stream =
      StreamController<Position>.broadcast();
  LatLng point = const LatLng(-6.360, 106.820);

  @override
  Future<LocationAccess> checkAccess() async => LocationAccess.ready;

  @override
  Future<LocationAccess> ensurePermission() async => LocationAccess.ready;

  @override
  Future<bool> serviceEnabled() async => true;

  @override
  Future<Position> currentPosition() async => _pos(point);

  @override
  Stream<Position> watchPositionStream({
    LocationAccuracy accuracy = LocationAccuracy.high,
    int distanceFilterM = 5,
  }) => _stream.stream;

  void emitPoint(LatLng next) {
    point = next;
    _stream.add(_pos(next));
  }

  Future<void> closeStream() => _stream.close();

  static Position _pos(LatLng pt) => Position(
    longitude: pt.longitude,
    latitude: pt.latitude,
    timestamp: DateTime(2026),
    accuracy: 6.0,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 45,
    headingAccuracy: 0,
    speed: 4.5,
    speedAccuracy: 0,
  );
}

ApiClient buildIntegrate04Api(Map<String, dynamic> state) {
  state.putIfAbsent('calls', () => <String>[]);
  state.putIfAbsent('presencePayloads', () => <Map<String, dynamic>>[]);
  state.putIfAbsent('dummyUsers', () => <Map<String, dynamic>>[]);
  state.putIfAbsent('etaStep', () => 0);

  return ApiClient(
    baseUrl: 'http://127.0.0.1:8000',
    client: MockClient((req) async {
      (state['calls'] as List<String>).add('${req.method} ${req.url.path}');
      final path = req.url.path;

      if (path == '/api/routes' || path.endsWith('/route-preview')) {
        return http.Response(
          jsonEncode({
            'incident_id': req.url.queryParameters['incident_id'] ?? 'inc-04',
            'distance_m': 810.0,
            'eta_s': 110.0,
            'source': 'osrm',
            'estimate_only': false,
            'coordinate_precision': path == '/api/routes' ? 'coarse' : 'coarse',
            'points': [
              [-6.360, 106.820],
              [-6.363, 106.824],
              [-6.365, 106.827],
            ],
            'routes': [
              {
                'index': 0,
                'distance_m': 810.0,
                'eta_s': 110.0,
                'points': [
                  [-6.360, 106.820],
                  [-6.363, 106.824],
                  [-6.365, 106.827],
                ],
                'steps': [
                  {
                    'name': 'Jl. Akses UI',
                    'distance_m': 810,
                    'eta_s': 110,
                    'maneuver_type': 'depart',
                    'modifier': '',
                  },
                ],
              },
              {
                'index': 1,
                'distance_m': 950.0,
                'eta_s': 145.0,
                'points': [
                  [-6.360, 106.820],
                  [-6.365, 106.827],
                ],
                'steps': [
                  {
                    'name': 'Jl. Alternatif Timur',
                    'distance_m': 950,
                    'eta_s': 145,
                    'maneuver_type': 'turn',
                    'modifier': 'right',
                  },
                ],
              },
            ],
          }),
          200,
        );
      }

      if (path == '/api/eta') {
        final fLat = double.tryParse(req.url.queryParameters['from_lat'] ?? '');
        final fLng = double.tryParse(req.url.queryParameters['from_lng'] ?? '');
        if (fLat == null ||
            fLng == null ||
            ((fLat - (-6.365)).abs() < 1e-6 &&
                (fLng - 106.827).abs() < 1e-6 &&
                state['allowSameCoordEta'] != true)) {
          return http.Response(
            '{"detail":"Invalid self-destination origin in /api/eta"}',
            422,
          );
        }
        final gate = state['etaGate'] as Completer<void>?;
        if (gate != null && !gate.isCompleted) {
          await gate.future;
        }
        if (state['etaError'] == true) {
          return http.Response('{"detail":"OSRM temporary failure"}', 503);
        }
        final step = (state['etaStep'] as int) + 1;
        state['etaStep'] = step;
        final arriveOn = (state['arriveOnEtaStep'] as int?) ?? 2;
        final arrived = step >= arriveOn;
        final dist = arrived ? 16.0 : (620.0 - step * 180.0).clamp(60.0, 900.0);
        return http.Response(
          jsonEncode({
            'incident_id': req.url.queryParameters['incident_id'] ?? 'inc-04',
            'distance_m': dist,
            'eta_s': arrived ? 2.0 : 48.0,
            'source': 'osrm',
            'estimate_only': false,
            'arrived': arrived,
            'points': [
              [-6.360, 106.820],
              [-6.363, 106.824],
              [-6.365, 106.827],
            ],
            'routes': [
              {
                'index': 0,
                'distance_m': dist,
                'eta_s': arrived ? 2.0 : 48.0,
                'points': [
                  [-6.360, 106.820],
                  [-6.363, 106.824],
                  [-6.365, 106.827],
                ],
                'steps': [
                  {
                    'name': 'Jl. Margonda',
                    'distance_m': dist,
                    'eta_s': arrived ? 2.0 : 48.0,
                    'maneuver_type': 'continue',
                    'modifier': '',
                  },
                ],
              },
            ],
          }),
          200,
        );
      }

      if (path == '/api/presence/location') {
        final body =
            jsonDecode(req.body.isEmpty ? '{}' : req.body)
                as Map<String, dynamic>;
        (state['presencePayloads'] as List<Map<String, dynamic>>).add(body);
        return http.Response(
          jsonEncode({'user_id': 'usr_dummy_04', 'is_online': true}),
          200,
        );
      }

      if (path.endsWith('/responder-location')) {
        final arrived = state['trackerArrived'] == true;
        return http.Response(
          jsonEncode({
            'incident_id': 'inc-04',
            'assigned': true,
            'online': true,
            'responder_name': state['responderName'] ?? 'Dummy Relawan 04',
            'latitude': arrived ? -6.36495 : -6.3625,
            'longitude': arrived ? 106.82695 : 106.8238,
            'distance_m': arrived ? 12.0 : 340.0,
            'eta_s': arrived ? 1.0 : 52.0,
            'arrived': arrived,
            'points': [
              [arrived ? -6.36495 : -6.3625, arrived ? 106.82695 : 106.8238],
              [-6.365, 106.827],
            ],
          }),
          200,
        );
      }

      if (path == '/api/admin/dummy-users') {
        final users = state['dummyUsers'] as List<Map<String, dynamic>>;
        if (req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final created = {
            'id': 'usr_dummy_${users.length + 1}',
            'username': body['username'],
            'display_name': body['display_name'] ?? body['username'],
            'role': body['role'] ?? 'volunteer',
            'is_dummy': true,
          };
          users.add(created);
          return http.Response(jsonEncode(created), 201);
        }
        final role = req.url.queryParameters['role'];
        final filtered = role == null
            ? users
            : users.where((u) => u['role'] == role).toList();
        return http.Response(jsonEncode(filtered), 200);
      }

      if (path.startsWith('/api/admin/dummy-users/')) {
        final id = req.url.pathSegments.last;
        final users = state['dummyUsers'] as List<Map<String, dynamic>>;
        final idx = users.indexWhere((u) => u['id'] == id);
        if (idx < 0) return http.Response('{"detail":"Not found"}', 404);
        if (req.method == 'PATCH') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          users[idx] = {...users[idx], ...body};
          return http.Response(jsonEncode(users[idx]), 200);
        }
        if (req.method == 'DELETE') {
          users.removeAt(idx);
          return http.Response(
            jsonEncode({'status': 'deleted', 'user_id': id}),
            200,
          );
        }
      }

      return http.Response('{}', 200);
    }),
  );
}

AuthSessionService makeInt04Session(
  ApiClient api, {
  String userId = 'usr_dummy_1',
  String role = 'volunteer',
  String name = 'Dummy Relawan 04',
}) {
  return AuthSessionService(api: api, inMemoryOnly: true)
    ..sessionNotifier.value = AuthSession(
      userId: userId,
      username: userId,
      displayName: name,
      role: role,
      roleOrDefault: role,
      verified: true,
      accessToken: 'tok-$userId',
    );
}
