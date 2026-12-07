import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api/api_http_exception.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/widgets/account/account_dialog.dart';
import 'package:commencys/widgets/map/osm_map_layers.dart';
import 'package:commencys/widgets/account/report_account_dialog.dart';
import 'package:commencys/widgets/settings/settings_sheet.dart';

void main() {
  test('ApiClient sends reported-accounts & multi-surface heartbeat payloads', () async {
    final requests = <Map<String, dynamic>>[];
    final client = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        requests.add({'path': req.url.path, 'method': req.method, 'body': req.body.isEmpty ? {} : jsonDecode(req.body)});
        if (req.url.path == '/api/reported-accounts' && req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'RA-101', 'status': 'Pending'}), 201);
        }
        if (req.url.path == '/api/reported-accounts/mine') {
          return http.Response(jsonEncode([{'id': 'RA-101'}]), 200);
        }
        if (req.url.path == '/api/presence/heartbeat') {
          return http.Response(jsonEncode({'status': 'ok'}), 200);
        }
        return http.Response('{"detail":"error"}', 422);
      }),
    );

    final created = await client.submitAccountReport(
      targetIdentifier: 'spammer',
      reason: 'Laporan palsu berulang',
      authorizationHeader: 'Bearer tok',
    );
    expect(created['id'], 'RA-101');
    final mine = await client.fetchMyAccountReports(authorizationHeader: 'Bearer tok');
    expect(mine.first['id'], 'RA-101');
    final hb = await client.sendPresenceHeartbeat(clientSurface: 'flutter_app', deviceId: 'dev-1', authorizationHeader: 'Bearer tok');
    expect(hb['status'], 'ok');
    expect((requests.last['body'] as Map)['client_surface'], 'flutter_app');
  });

  test('OsmMapNavigationLayers builds cluster circles only when >= 2 share clusterId', () {
    final now = DateTime.utc(2026, 11, 14);
    final single = Incident(id: '1', title: 'A', description: 'a', category: 'fire', urgency: 'P2', status: 'acknowledged', latitude: -6.36, longitude: 106.82, clusterId: 'CLS-1', createdAt: now);
    expect(OsmMapNavigationLayers.buildClusterCircles([single]), isEmpty);

    final peer = single.copyWith(id: '2', latitude: -6.3602, longitude: 106.8202, clusterId: 'CLS-1');
    final circles = OsmMapNavigationLayers.buildClusterCircles([single, peer]);
    expect(circles.length, 1);
    expect(circles.first.radius, 150.0);
  });

  testWidgets('ReportAccountDialog validates & submits via ApiClient without faking success', (tester) async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/users/directory' && req.method == 'GET') {
          return http.Response(jsonEncode([{'id': 'u_palsu', 'username': 'user_palsu', 'is_self': false}]), 200);
        }
        return http.Response('{"id":"RA-777","status":"Pending"}', 201);
      }),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => showDialog(
              context: ctx,
              builder: (_) => ReportAccountDialog(apiClient: api, authorizationHeader: 'Bearer jwt-test'),
            ),
            child: const Text('Buka Dialog'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Buka Dialog'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pump();
    expect(find.text('Pilih username yang tersedia dari daftar.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('report_username_input')), 'tidak_ada');
    await tester.pump();
    expect(find.byKey(const Key('report_username_dropdown')), findsOneWidget);
    expect(find.text('tidak_ada'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('report_username_input')), 'user_palsu');
    await tester.pump();
    await tester.tap(find.byKey(const Key('report_username_option_user_palsu')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('report_reason_input')), 'Mengirim laporan spam terus menerus');
    await tester.pump();
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('RA-777'), findsOneWidget);
  });

  testWidgets('AccountDialog and SettingsSheet exclude ReportAccount triggers and zero hardcoded PII mocks', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AccountDialog(onClose: () {}))));
    expect(find.text('+628117998790'), findsNothing);
    expect(find.text('wahibjosh@gmail.com'), findsNothing);
    expect(find.text('+6289681711280'), findsNothing);
    expect(find.text('Laporkan Akun Mencurigakan'), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsSheet(isSoundOn: true, onSoundChanged: (_) {}),
      ),
    ));
    expect(find.textContaining('+628117998790'), findsNothing);
    expect(find.textContaining('warga@ui.ac.id'), findsNothing);
    expect(find.text('Laporkan Akun / Penyalahgunaan'), findsNothing);
  });

  test('ApiHttpException propagates real 422 backend rejection', () async {
    final client = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((_) async => http.Response('{"detail":"Null bytes forbidden"}', 422)),
    );
    expect(
      () => client.submitAccountReport(targetIdentifier: 'x', reason: '12345', authorizationHeader: 'Bearer t'),
      throwsA(isA<ApiHttpException>()),
    );
  });
}
