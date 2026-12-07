import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:record/record.dart';

Uint8List samplePngBytes() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Uint8List sampleWavBytes() => Uint8List.fromList([
  0x52,
  0x49,
  0x46,
  0x46,
  0x24,
  0x00,
  0x00,
  0x00,
  0x57,
  0x41,
  0x56,
  0x45,
  0x66,
  0x6D,
  0x74,
  0x20,
  0x10,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x01,
  0x00,
  0x40,
  0x1F,
  0x00,
  0x00,
  0x80,
  0x3E,
  0x00,
  0x00,
  0x02,
  0x00,
  0x10,
  0x00,
  0x64,
  0x61,
  0x74,
  0x61,
  0x04,
  0x00,
  0x00,
  0x00,
  0x01,
  0x02,
  0x03,
  0x04,
]);

class FakeLocationService extends LocationService {
  LocationAccess access = LocationAccess.ready;
  LatLng coords = const LatLng(-6.3641, 106.8321);
  double accuracyM = 6.5;
  int checkCount = 0;
  int ensureCount = 0;

  @override
  Future<LocationAccess> checkAccess() async {
    checkCount += 1;
    return access;
  }

  @override
  Future<LocationAccess> ensurePermission() async {
    ensureCount += 1;
    return access;
  }

  @override
  Future<Position> currentPosition() async => Position(
    latitude: coords.latitude,
    longitude: coords.longitude,
    timestamp: DateTime(2026),
    accuracy: accuracyM,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

class FakeAudioRecorder implements AudioRecorder {
  bool granted = true;
  bool recording = false;
  bool paused = false;
  double currentDb = -20.0;
  int startCount = 0;
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  bool disposed = false;
  Directory? _tempDir;

  @override
  Future<bool> hasPermission({bool request = true}) async => granted;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    startCount += 1;
    recording = true;
    paused = false;
  }

  @override
  Future<void> pause() async {
    pauseCount += 1;
    paused = true;
    recording = false;
  }

  @override
  Future<void> resume() async {
    resumeCount += 1;
    paused = false;
    recording = true;
  }

  @override
  Future<bool> isRecording() async => recording;

  @override
  Future<bool> isPaused() async => paused;

  @override
  Future<Amplitude> getAmplitude() async =>
      Amplitude(current: currentDb, max: 0);

  @override
  Future<String?> stop() async {
    stopCount += 1;
    recording = false;
    paused = false;
    _tempDir ??= Directory.systemTemp.createTempSync('commencys_vn_test_');
    final f = File(
      '${_tempDir!.path}${Platform.pathSeparator}voice_$stopCount.m4a',
    );
    f.writeAsBytesSync(sampleWavBytes());
    return f.path;
  }

  @override
  Future<void> cancel() async => stop();

  @override
  Future<void> dispose() async {
    disposed = true;
    if (_tempDir != null && _tempDir!.existsSync()) {
      _tempDir!.deleteSync(recursive: true);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ApiClient buildStatefulFakeApi(Map<String, dynamic> state) {
  final incidents =
      state.putIfAbsent('incidents', () => <Map<String, dynamic>>[])
          as List<Map<String, dynamic>>;
  final presence =
      state.putIfAbsent('presence', () => <String, Map<String, dynamic>>{})
          as Map<String, Map<String, dynamic>>;
  final calls = state.putIfAbsent('calls', () => <String>[]) as List<String>;
  final authHeaders =
      state.putIfAbsent('authHeaders', () => <String?>[]) as List<String?>;

  return ApiClient(
    baseUrl: 'http://127.0.0.1:8000',
    client: MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      authHeaders.add(
        req.headers['Authorization'] ?? req.headers['authorization'],
      );
      final body = req.body.isNotEmpty
          ? jsonDecode(req.body) as Map<String, dynamic>
          : <String, dynamic>{};

      if (req.url.path == '/api/auth/login') {
        if (body['username_or_email'] == 'wahibjosh' &&
            body['password'] == 'joshwahib') {
          if (body['require_otp'] == true || body['otp_channel'] == 'email') {
            final loginOtp = (state['nextLoginOtp'] as String?) ?? '314159';
            state['activeOtp'] = loginOtp;
            state['otpPurpose'] = 'login';
            state['pendingUser'] = {
              'id': 'usr_wahibjosh',
              'username': 'wahibjosh',
              'display_name': 'Wahib Josh',
              'role': 'reporter',
              'phone': '+628117998790',
              'email': 'wahibjosh@gmail.com',
              'verified': true,
              'is_dummy': false,
              'protected': true,
              'initial_lat': -6.362,
              'initial_lng': 106.824,
              'created_at': '2026-11-14T00:00:00Z',
              'updated_at': '2026-11-14T01:00:00Z',
            };
            return http.Response(
              jsonEncode({
                'status': 'otp_required',
                'otp_required': true,
                'purpose': 'login',
                'challenge_id': 'otp_login_fake',
                'identifier': 'wahibjosh@gmail.com',
                'email': 'wahibjosh@gmail.com',
                'dev_otp_hint': loginOtp,
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'access_token': 'jwt.wahib',
              'token_type': 'bearer',
              'user': {
                'id': 'usr_wahibjosh',
                'username': 'wahibjosh',
                'display_name': 'Wahib Josh',
                'role': 'reporter',
                'phone': '+628117998790',
                'email': 'wahibjosh@gmail.com',
                'verified': true,
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'detail': 'Invalid credentials'}),
          401,
        );
      }
      if (req.url.path == '/api/auth/register') {
        state['pendingUser'] = body;
        state['activeOtp'] = '202688';
        state['otpPurpose'] = 'register';
        return http.Response(
          jsonEncode({'status': 'otp_sent', 'dev_otp_hint': '202688'}),
          201,
        );
      }
      if (req.url.path == '/api/auth/request-otp') {
        final nextOtp = (state['resendOtp'] as String?) ?? '774411';
        state['activeOtp'] = nextOtp;
        return http.Response(
          jsonEncode({
            'status': 'otp_required',
            'otp_required': true,
            'purpose': body['purpose'] ?? 'auto',
            'challenge_id': 'otp_resent_fake',
            'identifier': body['identifier'],
            'email': 'wahibjosh@gmail.com',
            'dev_otp_hint': nextOtp,
          }),
          200,
        );
      }
      if (req.url.path == '/api/auth/verify-otp') {
        final expectedOtp = (state['activeOtp'] as String?) ?? '202688';
        if (body['otp_code'] != expectedOtp) return http.Response(jsonEncode({'detail': 'Invalid OTP'}), 400);
        final u = (state['pendingUser'] as Map<String, dynamic>?) ?? {};
        final token = state['otpPurpose'] == 'login'
            ? 'jwt.login.otp'
            : 'jwt.registered';
        return http.Response(
          jsonEncode({
            'access_token': token,
            'token_type': 'bearer',
            'user': {
              'id': u['id'] ?? 'usr_reg_1',
              'username': u['username'] ?? 'newuser',
              'display_name': u['display_name'] ?? u['username'] ?? 'newuser',
              'role': u['role'] ?? 'reporter',
              'phone': u['phone'] ?? '',
              'email': u['email'] ?? '',
              'verified': true,
              'bio': u['bio'] ?? '',
              'instagram': u['instagram'] ?? '',
              'is_dummy': u['is_dummy'] ?? false,
              'protected': u['protected'] ?? false,
              'initial_lat': u['initial_lat'],
              'initial_lng': u['initial_lng'],
              'created_at': u['created_at'],
              'updated_at': u['updated_at'],
            },
          }),
          200,
        );
      }
      if (req.url.path == '/api/auth/logout') return http.Response(jsonEncode({'status': 'logged_out'}), 200);
      if (req.url.path == '/api/presence/offline') {
        presence.remove('usr_wahibjosh');
        return http.Response(jsonEncode({'status': 'offline'}), 200);
      }
      if (req.url.path == '/api/presence/location') {
        presence['usr_wahibjosh'] = {
          'user_id': 'usr_wahibjosh',
          'username': 'wahibjosh',
          'display_name': 'Wahib Josh',
          'role': 'reporter',
          'latitude': body['latitude'],
          'longitude': body['longitude'],
          'is_online': true,
          'is_self': true,
          'location_precision': 'exact',
        };
        return http.Response(jsonEncode(presence['usr_wahibjosh']), 200);
      }
      if (req.url.path == '/api/presence/users') return http.Response(jsonEncode(presence.values.toList()), 200);
      if (req.method == 'POST' &&
          (req.url.path == '/api/sos' || req.url.path == '/api/incidents')) {
        final item = {
          'id': 'inc-${incidents.length + 1}',
          'title': body['title'] ?? 'SOS Darurat',
          'description': body['description'] ?? 'Butuh Bantuan',
          'category': body['category'] ?? 'sos',
          'urgency': 'P1',
          'status': 'acknowledged',
          'latitude': body['latitude'],
          'longitude': body['longitude'],
          'location_source': body['location_source'],
          'reporter_name': body['reporter_name'] ?? 'wahibjosh',
          'reporter_ref': 'usr_wahibjosh',
          'photo_url': body['photo_url'] ?? (body['photo_data'] != null ? '/api/media/p1' : null),
          'voice_url': body['voice_url'] ?? (body['voice_data'] != null ? '/api/media/v1' : null),
          'voice_duration': body['voice_duration'],
          'is_voice_note': body['voice_data'] != null || body['voice_url'] != null,
        };
        incidents.insert(0, item);
        state['lastPayload'] = body;
        return http.Response(jsonEncode(item), 201);
      }
      if (req.url.path == '/api/incidents') return http.Response(jsonEncode(incidents), 200);
      if (req.url.path == '/api/routes') {
        final prof = req.url.queryParameters['profile'] ?? 'foot';
        state['lastRouteProfile'] = prof;
        final hist = (state['routeProfiles'] as List<String>? ?? <String>[])..add(prof);
        state['routeProfiles'] = hist;
        final oLat = double.tryParse(req.url.queryParameters['from_lat'] ?? '') ?? -6.3688;
        final oLng = double.tryParse(req.url.queryParameters['from_lng'] ?? '') ?? 106.8209;
        final dLat = double.tryParse(req.url.queryParameters['to_lat'] ?? '') ?? -6.3640;
        final dLng = double.tryParse(req.url.queryParameters['to_lng'] ?? '') ?? 106.8280;
        final eta = prof == 'foot' ? 420.0 : (prof == 'motorcycle' ? 55.0 : 75.0);
        final dist = prof == 'foot' ? 520.0 : (prof == 'motorcycle' ? 560.0 : 640.0);
        final midShift = prof == 'foot' ? 0.0002 : (prof == 'motorcycle' ? 0.0005 : 0.0009);
        return http.Response(
          jsonEncode({
            'source': 'osrm',
            'profile': prof,
            'estimate_only': false,
            'arrived': false,
            'distance_m': dist,
            'eta_s': eta,
            'routes': [
              {
                'index': 0,
                'distance_m': dist,
                'eta_s': eta,
                'points': [
                  [oLat, oLng],
                  [(oLat + dLat) / 2 + midShift, (oLng + dLng) / 2 - midShift],
                  [dLat, dLng],
                ],
                'steps': const [],
              },
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({}), 200);
    }),
  );
}
