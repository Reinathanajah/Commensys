import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/audio/audio_playback_backend.dart';
import 'package:commencys/services/config/app_config_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class MemConfigStorage implements AppConfigStorage {
  String? value;
  @override
  Future<void> deleteBaseUrl() async => value = null;
  @override
  Future<String?> readBaseUrl() async => value;
  @override
  Future<void> writeBaseUrl(String v) async => value = v;
}

class FakeAudioBackend implements AudioPlaybackBackend {
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();
  final _err = StreamController<String>.broadcast();
  final List<String> playedUrls = [];
  bool throwOnPlay = false;
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  Duration? lastSeek;

  @override
  Stream<Duration> get onPositionChanged => _pos.stream;
  @override
  Stream<Duration> get onDurationChanged => _dur.stream;
  @override
  Stream<void> get onComplete => _done.stream;
  @override
  Stream<String> get onError => _err.stream;

  void emitProgress(Duration pos, Duration dur) {
    _dur.add(dur);
    _pos.add(pos);
  }

  void emitComplete() => _done.add(null);
  void emitError(String msg) => _err.add(msg);

  @override
  Future<void> play(String url, {String? authorizationHeader}) async {
    if (throwOnPlay) throw StateError('Media stream 404');
    playedUrls.add(url);
    _dur.add(const Duration(seconds: 12));
  }

  @override
  Future<void> pause() async => pauseCount += 1;
  @override
  Future<void> resume() async => resumeCount += 1;
  @override
  Future<void> seek(Duration position) async => lastSeek = position;
  @override
  Future<void> stop() async => stopCount += 1;

  @override
  Future<void> dispose() async {
    await Future.wait([
      _pos.close(),
      _dur.close(),
      _done.close(),
      _err.close(),
    ]);
  }
}

ApiClient buildIntegrate02Api(Map<String, dynamic> state) {
  final incidents =
      state.putIfAbsent('incidents', () => <Map<String, dynamic>>[])
          as List<Map<String, dynamic>>;
  final idemKeys =
      state.putIfAbsent('idemKeys', () => <String>[]) as List<String>;
  return ApiClient(
    baseUrl: 'http://127.0.0.1:8000',
    client: MockClient((req) async {
      if (state['offline'] == true && !req.url.path.startsWith('/health')) {
        throw const SocketException('network unreachable');
      }
      if (state['http503'] == true &&
          req.url.path == '/api/incidents' &&
          req.method == 'POST') {
        return http.Response('{"detail":"db busy"}', 503);
      }
      final body = req.body.isNotEmpty
          ? jsonDecode(req.body) as Map<String, dynamic>
          : <String, dynamic>{};
      if (req.url.path == '/health') return http.Response(jsonEncode({'status': 'ok'}), 200);
      if (req.url.path == '/health/database') {
        return http.Response(
          jsonEncode({'mode': 'sqlite', 'ready': true}),
          200,
        );
      }
      if (req.url.path == '/api/incidents' && req.method == 'GET') return http.Response(jsonEncode(incidents), 200);
      if ((req.url.path == '/api/sos' || req.url.path == '/api/incidents') &&
          req.method == 'POST') {
        final key =
            req.headers['idempotency-key'] ??
            req.headers['Idempotency-Key'] ??
            '';
        if (key.isNotEmpty) idemKeys.add(key);
        final item = {
          'id': 'inc-${incidents.length + 1}',
          'title': body['title'] ?? 'SOS Darurat',
          'description': body['description'] ?? 'Butuh pertolongan',
          'category': body['category'] ?? 'sos',
          'urgency': 'P1',
          'status': 'acknowledged',
          'latitude': body['latitude'] ?? -6.36,
          'longitude': body['longitude'] ?? 106.83,
          'location_source': body['location_source'] ?? 'gps',
          'created_at': '2026-11-14T12:00:00Z',
        };
        incidents.insert(0, item);
        return http.Response(jsonEncode(item), 201);
      }
      if (req.url.path.endsWith('/accept')) {
        final id = req.url.pathSegments[2];
        final row = incidents.firstWhere((e) => e['id'] == id);
        row['status'] = 'accepted';
        return http.Response(jsonEncode(row), 200);
      }
      if (req.url.path.endsWith('/resolve')) {
        final id = req.url.pathSegments[2];
        final row = incidents.firstWhere((e) => e['id'] == id);
        row['status'] = 'resolved';
        return http.Response(jsonEncode(row), 200);
      }
      return http.Response('{}', 200);
    }),
  );
}
