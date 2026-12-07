import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/audio/audio_playback_backend.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/audio/incident_audio_player_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/offline/offline_queue_storage.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';

class _FakeAudioBackend implements AudioPlaybackBackend {
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();
  final _err = StreamController<String>.broadcast();
  String? activeUrl;
  bool throwOnPlay = false;
  int stopCount = 0;

  @override
  Stream<Duration> get onPositionChanged => _pos.stream;
  @override
  Stream<Duration> get onDurationChanged => _dur.stream;
  @override
  Stream<void> get onComplete => _done.stream;
  @override
  Stream<String> get onError => _err.stream;
  @override
  Future<void> play(String url, {String? authorizationHeader}) async {
    if (throwOnPlay) throw StateError('Audio stream 404');
    activeUrl = url;
    _dur.add(const Duration(seconds: 12));
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() async {
    stopCount += 1;
    activeUrl = null;
  }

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

void main() {
  test(
    'INT02-WS-01: CoordinationSocket decodes events, sends ping, and reconnects on drop',
    () async {
      final channels = <FakeWebSocketChannel>[];
      final socket = CoordinationSocket(
        url: 'ws://localhost:8000/ws/alerts',
        heartbeatInterval: const Duration(milliseconds: 25),
        backoffDelays: const [Duration(milliseconds: 20)],
        channelFactory: (_) {
          final ch = FakeWebSocketChannel();
          channels.add(ch);
          return ch;
        },
      );
      final events = <Map<String, dynamic>>[];
      final sub = socket.messages.listen(events.add);

      socket.connect();
      channels.first.incoming.add(
        jsonEncode({'type': 'incident.created', 'id': 'inc-1'}),
      );
      await Future.delayed(const Duration(milliseconds: 40));
      expect(events.any((e) => e['type'] == 'incident.created'), isTrue);
      expect(
        channels.first.sentFrames.any((f) => jsonDecode(f)['type'] == 'ping'),
        isTrue,
      );

      await channels.first.incoming.close();
      await Future.delayed(const Duration(milliseconds: 45));
      expect(channels.length, greaterThanOrEqualTo(2));

      await sub.cancel();
      socket.dispose();
    },
  );

  test(
    'INT02-QUEUE-01: OfflineSubmissionQueue preserves Idempotency-Key and auto-flushes on WS reconnect',
    () async {
      var online = false;
      final sentKeys = <String>[];
      final api = ApiClient(
        baseUrl: 'http://commencys.test',
        client: MockClient((req) async {
          if (!online) throw const SocketException('offline');
          sentKeys.add(req.headers['idempotency-key'] ?? '');
          return http.Response(
            jsonEncode({
              'id': 'sos-replayed-1',
              'title': 'SOS',
              'description': '',
              'category': 'sos',
              'urgency': 'P1',
              'status': 'acknowledged',
              'latitude': -6.2,
              'longitude': 106.8,
              'location_source': 'manual',
              'created_at': '2026-11-14T12:00:00Z',
            }),
            201,
          );
        }),
      );
      final socket = CoordinationSocket(
        channelFactory: (_) => FakeWebSocketChannel(),
      );
      final queue = OfflineSubmissionQueue(
        api: api,
        store: MemoryOfflineQueueStore(),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      final loc = LiveLocationController(
        locationService: LocationService(),
        api: api,
        authSession: auth,
      );
      await loc.setManualPoint(
        const LatLng(-6.2, 106.8),
        locationName: 'Depok',
      );
      final coherence = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: loc,
        socket: socket,
        offlineQueue: queue,
      );

      final queued = await coherence.dispatchSos(
        idempotencyKey: 'idem-keep-01',
      );
      expect(queued.status, 'queued_offline');
      expect(queue.pendingCount, 1);

      online = true;
      socket.connect();
      await Future.delayed(const Duration(milliseconds: 40));
      expect(queue.pendingCount, 0);
      expect(sentKeys, ['idem-keep-01']);

      coherence.dispose();
      queue.dispose();
      socket.dispose();
      loc.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  test(
    'INT02-AUDIO-01: IncidentAudioPlayerService enforces single-active-player lock & errors',
    () async {
      final backend = _FakeAudioBackend();
      final player = IncidentAudioPlayerService(backend: backend);

      await player.togglePlay(
        voiceId: 'v1',
        url: 'http://commencys.test/m/1.wav',
      );
      expect(player.playingVoiceId, 'v1');
      expect(player.isPlaying, isTrue);

      await player.togglePlay(
        voiceId: 'v2',
        url: 'http://commencys.test/m/2.wav',
      );
      expect(player.playingVoiceId, 'v2');
      expect(backend.stopCount, greaterThanOrEqualTo(2));

      backend.throwOnPlay = true;
      await player.togglePlay(
        voiceId: 'v3',
        url: 'http://commencys.test/m/missing.wav',
      );
      expect(player.playingVoiceId, isNull);
      expect(player.errorMessage, contains('404'));
      player.dispose();
    },
  );
}
