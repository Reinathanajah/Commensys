import 'dart:async';
import 'dart:convert';

import 'package:commencys/screens/map/map_camera_and_avatars.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/app_config.dart';
import 'package:commencys/services/app_error_logger.dart';
import 'package:commencys/services/config/app_config_store.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/settings/backend_connection_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../Test_Support/flutter/fake_ws_channel.dart';

class _InMemoryAppConfigStorage implements AppConfigStorage {
  String? saved;

  @override
  Future<void> deleteBaseUrl() async => saved = null;

  @override
  Future<String?> readBaseUrl() async => saved;

  @override
  Future<void> writeBaseUrl(String value) async => saved = value;
}

void main() {
  test(
    'AppConfig normalizes URLs, rejects malformed URIs, maps ws(s) & persists cleanly',
    () async {
      final mem = _InMemoryAppConfigStorage();
      AppConfig.configureStorage(mem);

      expect(
        AppConfig.normalizeAndValidate('  http://10.0.2.2:8000/ '),
        'http://10.0.2.2:8000',
      );
      expect(
        () => AppConfig.normalizeAndValidate('ftp://invalid-host'),
        throwsArgumentError,
      );
      expect(
        () => AppConfig.normalizeAndValidate('http://'),
        throwsArgumentError,
      );
      expect(
        AppConfig.wsUrlFor('http://127.0.0.1:8000'),
        'ws://127.0.0.1:8000/ws/alerts',
      );
      expect(
        AppConfig.wsUrlFor('https://api.commensys.local/'),
        'wss://api.commensys.local/ws/alerts',
      );

      await AppConfig.saveBaseUrl('http://127.0.0.1:8000/');
      expect(mem.saved, 'http://127.0.0.1:8000');
      expect(AppConfig.baseUrl, 'http://127.0.0.1:8000');

      final restored = await AppConfig.loadSavedBaseUrl();
      expect(restored, 'http://127.0.0.1:8000');

      await AppConfig.resetBaseUrl();
      expect(mem.saved, isNull);
      expect(AppConfig.baseUrl, AppConfig.defaultBaseUrl);
    },
  );

  testWidgets(
    'BackendConnectionCard saves URL, reconnects socket, probes /health + /health/database & handles failures',
    (tester) async {
      final mem = _InMemoryAppConfigStorage();
      AppConfig.configureStorage(mem);
      await AppConfig.resetBaseUrl();

      var probeFail = false;
      final probedPaths = <String>[];
      final mockHttp = MockClient((request) async {
        probedPaths.add(request.url.path);
        if (probeFail) {
          return http.Response(jsonEncode({'detail': 'PostgreSQL down'}), 503);
        }
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({'status': 'ok', 'service': 'commencys-mvp'}),
            200,
          );
        }
        if (request.url.path == '/health/database') {
          return http.Response(
            jsonEncode({
              'ready': true,
              'storage_backend': 'sqlite',
              'mode': 'sqlite-local',
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final connectedUris = <Uri>[];
      final socket = CoordinationSocket(
        url: 'ws://localhost:8000/ws/alerts',
        channelFactory: (uri) {
          connectedUris.add(uri);
          return FakeWebSocketChannel();
        },
      );
      final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: mockHttp);
      final queue = OfflineSubmissionQueue(api: api);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BackendConnectionCard(
              api: api,
              socket: socket,
              offlineQueue: queue,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Update URL -> tap 'Simpan & Uji Koneksi'
      await tester.enterText(find.byType(TextField), 'http://10.0.2.2:8000/');
      await tester.tap(find.text('Simpan & Uji Koneksi'));
      await tester.pumpAndSettle();

      expect(mem.saved, 'http://10.0.2.2:8000');
      expect(connectedUris.last.toString(), 'ws://10.0.2.2:8000/ws/alerts');
      expect(probedPaths, ['/health', '/health/database']);
      expect(find.text('Terhubung (ok, DB: sqlite-local)'), findsOneWidget);

      // 2. Simulate backend unreachable / 503 -> displays honest error status and logs handled error
      clearHandledErrorLogForTests();
      probeFail = true;
      await tester.tap(find.text('Simpan & Uji Koneksi'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Gagal terhubung:'), findsOneWidget);
      expect(recentHandledErrors.any((e) => e.area == 'settings.backend_probe'), isTrue);

      // 3. Tap 'Reset Default' -> restores AppConfig.defaultBaseUrl & reconnects socket
      await tester.tap(find.text('Reset Default'));
      await tester.pumpAndSettle();
      expect(mem.saved, isNull);
      expect(find.text('Alamat dikembalikan ke default.'), findsOneWidget);
      expect(
        connectedUris.last.toString(),
        AppConfig.wsUrlFor(AppConfig.defaultBaseUrl),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      socket.dispose();
      api.dispose();
    },
  );

  test(
    'ApiClient.fetchIncidents handles {} and wrapped list maps cleanly',
    () async {
      var mode = 0;
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((_) async {
          if (mode == 0) return http.Response('{}', 200);
          if (mode == 1) {
            return http.Response(
              jsonEncode({
                'incidents': [
                  {'id': 'INC-WRAP-1', 'title': 'Ok'},
                ],
              }),
              200,
            );
          }
          return http.Response('{"unexpected":"value"}', 200);
        }),
      );
      expect(await api.fetchIncidents(authorizationHeader: 'Bearer x'), isEmpty);
      mode = 1;
      final wrapped = await api.fetchIncidents(authorizationHeader: 'Bearer x');
      expect(wrapped.single['id'], 'INC-WRAP-1');
      mode = 2;
      await expectLater(
        () => api.fetchIncidents(authorizationHeader: 'Bearer x'),
        throwsFormatException,
      );
      api.dispose();
    },
  );

  test(
    'fetchMapIncidentList returns null (never []) and logs MapIncidents on API/timeout failures',
    () async {
      clearHandledErrorLogForTests();
      var throwTimeout = false;
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((_) async {
          if (throwTimeout) throw TimeoutException('map timed out');
          return http.Response(jsonEncode({'detail': 'Map index busy'}), 503);
        }),
      );
      addTearDown(api.dispose);

      expect(await fetchMapIncidentList(api: api, authHeader: 'Bearer x'), isNull);
      throwTimeout = true;
      expect(await fetchMapIncidentList(api: api, authHeader: 'Bearer x'), isNull);
      expect(recentHandledErrors.where((e) => e.area == 'MapIncidents').length, 2);
    },
  );
}
