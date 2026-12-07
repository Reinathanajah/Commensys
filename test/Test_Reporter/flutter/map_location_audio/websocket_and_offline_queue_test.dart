import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/offline/offline_queue_storage.dart';
import 'package:commencys/services/offline/queued_submission.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';

void main() {
  test(
    'CoordinationSocket attaches token query, ignores malformed JSON, sends ping, reconnects & disposes cleanly',
    () async {
      final openedUris = <Uri>[];
      final channels = <FakeWebSocketChannel>[];
      final socket = CoordinationSocket(
        url: 'ws://127.0.0.1:8000/ws/alerts',
        authToken: 'jwt.ws.123',
        heartbeatInterval: const Duration(milliseconds: 25),
        backoffDelays: const [
          Duration(milliseconds: 15),
          Duration(milliseconds: 30),
        ],
        channelFactory: (uri) {
          openedUris.add(uri);
          final ch = FakeWebSocketChannel();
          channels.add(ch);
          return ch;
        },
      );
      final received = <Map<String, dynamic>>[];
      final sub = socket.messages.listen(received.add);

      socket.connect();
      expect(socket.isConnected, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(socket.isConnected, isTrue);
      expect(openedUris.single.queryParameters['token'], 'jwt.ws.123');

      // Malformed text does not crash stream; valid JSON frame routes normally
      channels.first.incoming.add('not-valid-json');
      channels.first.incoming.add(
        jsonEncode({'type': 'incident.created', 'id': 'inc-ws-1'}),
      );
      await Future.delayed(const Duration(milliseconds: 40));
      expect(received.single['id'], 'inc-ws-1');
      expect(
        channels.first.sentFrames.any((f) => jsonDecode(f)['type'] == 'ping'),
        isTrue,
      );

      // Server drop triggers exponential backoff reconnect
      await channels.first.incoming.close();
      await Future.delayed(const Duration(milliseconds: 40));
      expect(channels.length, greaterThanOrEqualTo(2));

      // Manual disconnect/dispose cancels timers & emits no further events
      socket.disconnect();
      expect(socket.isConnected, isFalse);
      await sub.cancel();
      socket.dispose();
    },
  );

  test(
    'OfflineSubmissionQueue persists across reload, keeps Idempotency-Key on retry & skips 4xx poison',
    () async {
      var mode = 'offline';
      final sentKeys = <String>[];
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          if (mode == 'offline') throw const SocketException('offline');
          if (mode == 'bad422' && (req.body.contains('bad-title'))) {
            return http.Response('{"detail":"validation error"}', 422);
          }
          sentKeys.add(req.headers['idempotency-key'] ?? '');
          return http.Response(
            jsonEncode({
              'id': 'synced-${sentKeys.length}',
              'title': 'SOS',
              'description': '',
              'category': 'sos',
              'urgency': 'P1',
              'status': 'acknowledged',
              'latitude': -6.36,
              'longitude': 106.83,
              'location_source': 'gps',
              'created_at': '2026-11-14T12:00:00Z',
            }),
            201,
          );
        }),
      );
      final persistentStore = MemoryOfflineQueueStore();
      final q1 = OfflineSubmissionQueue(api: api, store: persistentStore);
      await q1.enqueue(
        QueuedSubmission(
          idempotencyKey: 'idem-poison',
          type: 'incident',
          payload: {
            'title': 'bad-title',
            'description': 'x',
            'category': 'other',
            'latitude': -6.3,
            'longitude': 106.8,
            'location_source': 'manual',
          },
          queuedAt: DateTime(2026),
        ),
      );
      await q1.enqueue(
        QueuedSubmission(
          idempotencyKey: 'idem-sos-valid',
          type: 'sos',
          payload: {
            'latitude': -6.36,
            'longitude': 106.83,
            'location_source': 'gps',
            'description': 'Help',
          },
          queuedAt: DateTime(2026),
        ),
      );

      // While offline -> attempt count increments and items remain persisted
      expect(await q1.flush(authorizationHeader: 'Bearer tok'), 0);
      expect(q1.pendingItems.first.attempts, 1);
      q1.dispose();

      // Reload from persistent storage -> still has 2 items; 422 poison dropped while valid SOS flushes
      mode = 'bad422';
      final q2 = OfflineSubmissionQueue(api: api, store: persistentStore);
      final syncedCount = await q2.flush(authorizationHeader: 'Bearer tok');
      expect(syncedCount, 1);
      expect(q2.pendingCount, 0);
      expect(sentKeys, ['idem-sos-valid']);

      q2.dispose();
      api.dispose();
    },
  );

  test(
    'INT02 WS handshake delays connected state until ready, drops pong, & clearAuthToken strips token',
    () async {
      final openedUris = <Uri>[];
      final readyCh = _DelayedChannel();
      final errCh = _DelayedChannel();
      var idx = 0;
      final socket = CoordinationSocket(
        url: 'ws://127.0.0.1:8000/ws/alerts',
        authToken: 'initial-jwt',
        backoffDelays: const [Duration(milliseconds: 500)],
        channelFactory: (uri) {
          openedUris.add(uri);
          return idx++ == 0 ? readyCh : errCh;
        },
      );
      final events = <Map<String, dynamic>>[];
      final sub = socket.messages.listen(events.add);

      socket.connect();
      expect(socket.isConnected, isFalse);
      readyCh.completer.complete();
      await Future<void>.delayed(Duration.zero);
      expect(socket.isConnected, isTrue);

      readyCh.incoming.add(jsonEncode({'type': 'pong', 'ts': 'now'}));
      readyCh.incoming.add(
        jsonEncode({'type': 'incident.broadcast', 'id': 'i-2'}),
      );
      await Future<void>.delayed(Duration.zero);
      expect(events.map((e) => e['type']).toList(), ['incident.broadcast']);

      socket.connect(clearAuthToken: true);
      expect(openedUris.last.queryParameters.containsKey('token'), isFalse);
      errCh.completer.completeError(const SocketException('refused'));
      await Future<void>.delayed(Duration.zero);
      expect(socket.isConnected, isFalse);

      await sub.cancel();
      socket.dispose();
    },
  );
}

class _DelayedChannel extends FakeWebSocketChannel {
  final Completer<void> completer = Completer<void>();
  @override
  Future<void> get ready => completer.future;
}
