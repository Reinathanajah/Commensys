import 'dart:convert';
import 'dart:io';

import 'package:commencys/app_shell.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/app_config.dart';
import 'package:commencys/services/config/app_config_store.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../Test_Support/flutter/fake_ws_channel.dart';

class _InMemoryAppConfigStorage implements AppConfigStorage {
  String? saved = 'http://127.0.0.1:8000';

  @override
  Future<void> deleteBaseUrl() async => saved = null;

  @override
  Future<String?> readBaseUrl() async => saved;

  @override
  Future<void> writeBaseUrl(String value) async => saved = value;
}

void main() {
  testWidgets(
    'Pure Mobile Surface: AppShell renders without desktop Admin CAD or _handleStudioKey',
    (WidgetTester tester) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      AppConfig.configureStorage(_InMemoryAppConfigStorage());

      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((request) async {
          return http.Response(jsonEncode([]), 200);
        }),
      );
      final socket = CoordinationSocket(
        channelFactory: (_) => FakeWebSocketChannel(),
      );
      final queue = OfflineSubmissionQueue(api: api);

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            // Ahem test font is ~1.0em per char; 0.7 scale approximates proportional UI font widths cleanly.
            data: const MediaQueryData(
              size: Size(1280, 900),
              textScaler: TextScaler.linear(0.7),
            ),
            child: AppShell(
              initialTab: 1,
              api: api,
              socket: socket,
              offlineQueue: queue,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Admin CAD'), findsNothing);
      expect(find.text('Studio Reporter'), findsNothing);
      // Verify Admin Web CAD DOM controls never bleed into Flutter widgets
      expect(find.text('Query Backend'), findsNothing);
      expect(find.text('Uji Laya AI'), findsNothing);

      // Dispose cleanly before test exits so zero timers linger
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      socket.dispose();
      api.dispose();
    },
  );

  test(
    'Dart lib/ tree contains zero Admin CAD installer, Node-RED vault, desktop studio key, or audit export code',
    () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);
      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(dartFiles, isNotEmpty);

      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        expect(
          content.contains('/api/admin/package/bundle'),
          isFalse,
          reason: 'Pure Surface violation in ${file.path}',
        );
        expect(
          content.contains('/api/audit/export'),
          isFalse,
          reason: 'Pure Surface violation in ${file.path}',
        );
        expect(
          content.contains('encryptFlowsCredentials'),
          isFalse,
          reason: 'Pure Surface violation in ${file.path}',
        );
        expect(
          content.contains('_handleStudioKey'),
          isFalse,
          reason: 'Legacy desktop switcher violation in ${file.path}',
        );
      }
    },
  );
}
