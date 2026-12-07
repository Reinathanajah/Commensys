import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/account/account_dialog.dart';
import 'package:commencys/widgets/account/report_account_dialog.dart';
import 'package:commencys/widgets/profile/commensys_avatar.dart';
import 'package:commencys/widgets/profile/profile_report_account_card.dart';
import 'package:commencys/widgets/settings/settings_sheet.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';

void main() {
  test('ApiClient sends real account report, heartbeat & offline on signOut', () async {
    final recorded = <Map<String, dynamic>>[];
    final mockHttp = MockClient((req) async {
      recorded.add({
        'method': req.method,
        'path': req.url.path,
        'auth': req.headers['authorization'],
        'body': req.body.isEmpty ? null : jsonDecode(req.body),
      });
      if (req.url.path == '/api/auth/login') {
        return http.Response(
          jsonEncode({
            'access_token': 'tok-wahib',
            'token_type': 'bearer',
            'user': {
              'id': 'user-rep-1',
              'username': 'wahibjosh',
              'email': 'wahibjosh@gmail.com',
              'phone': '+628111111111',
              'role': 'reporter',
              'verified': true,
              'display_name': 'Josh Wahib',
            },
          }),
          200,
        );
      }
      if (req.url.path == '/api/reported-accounts' && req.method == 'POST') {
        return http.Response(
          jsonEncode({'id': 'RA-101', 'reportId': 'RA-101', 'status': 'Proceed'}),
          201,
        );
      }
      if (req.url.path == '/api/reported-accounts/mine') {
        return http.Response(
          jsonEncode([
            {'id': 'RA-101', 'status': 'Closed', 'adminResponse': 'Ditangani'},
          ]),
          200,
        );
      }
      return http.Response(jsonEncode({'status': 'ok'}), 200);
    });

    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: mockHttp);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    final session = await auth.signIn(username: 'wahibjosh@gmail.com', password: 'joshwahib');
    expect(session.username, 'wahibjosh');

    final created = await api.submitAccountReport(
      targetIdentifier: 'ahmad@commensys.local',
      reason: 'Laporan spam berulang kali',
      incidentId: 'INC-77',
      authorizationHeader: session.authorizationHeader,
    );
    expect(created['reportId'], 'RA-101');

    final mine = await api.fetchMyAccountReports(authorizationHeader: session.authorizationHeader);
    expect(mine.single['adminResponse'], 'Ditangani');

    await api.sendPresenceHeartbeat(
      clientSurface: 'flutter_app',
      deviceId: 'pixel-8',
      authorizationHeader: session.authorizationHeader,
    );

    await auth.signOut();

    final paths = recorded.map((e) => '${e['method']} ${e['path']}').toList();
    expect(paths, contains('POST /api/reported-accounts'));
    expect(paths, contains('GET /api/reported-accounts/mine'));
    expect(paths, contains('POST /api/presence/heartbeat'));
    expect(paths, contains('POST /api/presence/offline'));
    expect(paths, contains('POST /api/auth/logout'));

    final hb = recorded.firstWhere((e) => e['path'] == '/api/presence/heartbeat');
    expect(hb['body']['client_surface'], 'flutter_app');
    expect(hb['body']['device_id'], 'pixel-8');
  });

  testWidgets('ReportAccountDialog validates, surfaces 422, and submits real report', (tester) async {
    final submitted = <Map<String, dynamic>>[];
    bool returnError = true;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/users/directory' && req.method == 'GET') {
          return http.Response(jsonEncode([{'id': 'u_target', 'username': 'target_akun', 'is_self': false}]), 200);
        }
        submitted.add(jsonDecode(req.body) as Map<String, dynamic>);
        if (returnError) {
          return http.Response(jsonEncode({'detail': 'Alasan ditolak server'}), 422);
        }
        return http.Response(jsonEncode({'id': 'RA-202', 'status': 'Proceed'}), 201);
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showDialog(
                  context: ctx,
                  builder: (_) => ReportAccountDialog(
                    apiClient: api,
                    authorizationHeader: 'Bearer tok-rep',
                    initialTarget: 'target_akun',
                  ),
                ),
                child: const Text('Buka Dialog'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Buka Dialog'));
    await tester.pumpAndSettle();
    expect(find.text('0/200'), findsOneWidget);
    expect(tester.widget<Icon>(find.byIcon(Icons.flag_rounded)).color, AppTokens.navyCanvasTop);
    expect(tester.widget<Icon>(find.byIcon(Icons.send_rounded)).color, AppTokens.navyCanvasTop);
    expect(tester.widget<Text>(find.text('Laporkan Akun')).style?.color, Colors.black);
    expect(tester.widget<Text>(find.text('Batal')).style?.color, Colors.black);
    expect(tester.widget<Text>(find.text('Kirim')).style?.color, Colors.black);

    // Short reason (< 10 chars) blocked locally before network call.
    await tester.enterText(find.byKey(const Key('report_reason_input')), 'bad');
    await tester.pump();
    expect(find.text('3/200'), findsOneWidget);
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pump();
    expect(find.text('Alasan pelaporan harus 10 hingga 200 karakter aman.'), findsOneWidget);
    expect(submitted, isEmpty);

    // Valid reason hitting server 422 stays open and shows server message.
    await tester.enterText(find.byKey(const Key('report_reason_input')), 'Mengirim alarm palsu terus menerus');
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pumpAndSettle();
    expect(submitted.length, 1);
    expect(find.textContaining('Alasan ditolak server'), findsOneWidget);

    // Retry with 201 closes dialog and displays confirmation SnackBar.
    returnError = false;
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pumpAndSettle();
    expect(submitted.length, 2);
    expect(submitted.last['target_identifier'], 'target_akun');
    expect(submitted.last['target_user_id'], 'u_target');
    expect(find.byType(ReportAccountDialog), findsNothing);
    expect(find.textContaining('RA-202'), findsOneWidget);
  });

  testWidgets('SettingsSheet & AccountDialog exclude ReportAccount; Edit Profile is sole report entry', (tester) async {
    final calls = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/users/directory' && req.method == 'GET') {
          return http.Response(jsonEncode([{'id': 'u_anon', 'username': 'pelaku_anon', 'is_self': false}]), 200);
        }
        if (req.url.path == '/api/reported-accounts/mine' && req.method == 'GET') {
          return http.Response('[]', 200);
        }
        calls.add({
          'path': req.url.path,
          'auth': req.headers['authorization'],
          'body': jsonDecode(req.body),
        });
        return http.Response(jsonEncode({'id': 'RA-303', 'status': 'Proceed'}), 201);
      }),
    );
    final auth = AuthSessionService(api: api)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'tok-account',
        'user': {'id': 'u_me', 'username': 'warga_aman', 'display_name': 'Warga Aman', 'role': 'reporter', 'verified': true},
      });
    addTearDown(() {
      auth.dispose();
      api.dispose();
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              SettingsSheet(isSoundOn: true, onSoundChanged: (_) {}, apiClient: api, authSession: auth),
              AccountDialog(onClose: () {}, apiClient: api, authSession: auth),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Laporkan Akun / Penyalahgunaan'), findsNothing);
    expect(find.text('Laporkan Akun Mencurigakan'), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SosSettingsModal(
            isSoundOn: true,
            onSoundToggled: (_) {},
            onBack: () {},
            authSession: auth,
            api: api,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('edit_profile_report_account_trigger')));
    await tester.tap(find.byKey(const Key('edit_profile_report_account_trigger')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('report_username_input')), 'pelaku');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('report_username_option_pelaku_anon')));
    await tester.tap(find.byKey(const Key('report_username_option_pelaku_anon')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('report_reason_input')), 'Spam darurat berulang di gedung C');
    await tester.ensureVisible(find.byKey(const Key('report_submit_btn')));
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pumpAndSettle();

    expect(calls.length, 1);
    expect(calls.single['path'], '/api/reported-accounts');
    expect(calls.single['auth'], 'Bearer tok-account');
    expect(calls.single['body']['target_identifier'], 'pelaku_anon');
    expect(calls.single['body']['target_user_id'], 'u_anon');
  });

  testWidgets('ReportAccountDialog surfaces local directory failure retry & recovers on tap', (tester) async {
    var dirCalls = 0;
    final api = ApiClient(
      client: MockClient((req) async {
        if (req.url.path == '/api/users/directory') {
          dirCalls++;
          if (dirCalls <= 2) return http.Response(jsonEncode({'detail': 'cold db timeout'}), 503);
          return http.Response(
            jsonEncode([{'id': 'u_josh', 'username': 'wahibjosh', 'display_name': 'Josh Wahib', 'role': 'reporter', 'verified': true}]),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ReportAccountDialog(apiClient: api, authorizationHeader: 'Bearer tok-retry')),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('report_username_input')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('report_username_retry_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('report_username_retry_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('report_username_option_wahibjosh')), findsOneWidget);
  });

  testWidgets('ProfileReportAccountCard opens popup ReportAccountDialog via right arrow & enforces dropdown/0..200 validation', (tester) async {
    final submitted = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/users/directory' && req.method == 'GET') {
          return http.Response(
            jsonEncode([
              {'id': 'u_self', 'username': 'pelapor_aktif', 'is_self': true},
              {'id': 'u_spam', 'username': 'akun_spam_x', 'is_self': false},
            ]),
            200,
          );
        }
        if (req.url.path == '/api/reported-accounts' && req.method == 'POST') {
          submitted.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(jsonEncode({'id': 'RA-NEW-9', 'status': 'Proceed'}), 201);
        }
        return http.Response('{"detail":"error"}', 500);
      }),
    );
    final auth = AuthSessionService(api: api);
    auth.sessionNotifier.value = AuthSession.fromApiPayload({
      'access_token': 'jwt-prof',
      'user': {
        'id': 'u_prof',
        'username': 'pelapor_aktif',
        'display_name': 'Pelapor Aktif',
        'role': 'reporter',
        'verified': true,
      },
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF081220),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ProfileReportAccountCard(authSession: auth, api: api),
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
    expect(find.text('Riwayat Laporan Saya'), findsNothing);
    await tester.tap(find.byKey(const Key('edit_profile_report_account_trigger')));
    await tester.pumpAndSettle();
    expect(find.byType(ReportAccountDialog), findsOneWidget);
    final usernameField = tester.widget<TextField>(find.byKey(const Key('report_username_input')));
    expect(usernameField.decoration?.hintText, 'Username');
    expect(find.byKey(const Key('report_reason_counter')), findsOneWidget);
    expect(find.text('0/200'), findsOneWidget);

    // Unlisted username produces blank dropdown and blocks arbitrary submission.
    await tester.enterText(find.byKey(const Key('report_username_input')), 'tidak_terdaftar');
    await tester.pump();
    expect(find.byKey(const Key('report_username_dropdown')), findsOneWidget);
    expect(find.byKey(const Key('report_username_option_akun_spam_x')), findsNothing);
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pump();
    expect(find.text('Pilih username yang tersedia dari daftar.'), findsOneWidget);
    expect(submitted, isEmpty);

    // Matching username appears (excluding self), selection enables reason validation (<10 chars blocked).
    await tester.enterText(find.byKey(const Key('report_username_input')), 'akun_spam');
    await tester.pump();
    expect(find.byKey(const Key('report_username_option_pelapor_aktif')), findsNothing);
    await tester.tap(find.byKey(const Key('report_username_option_akun_spam_x')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('report_reason_input')), 'pendek');
    await tester.pump();
    expect(find.text('6/200'), findsOneWidget);
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pump();
    expect(find.text('Alasan pelaporan harus 10 hingga 200 karakter aman.'), findsOneWidget);
    expect(submitted, isEmpty);

    await tester.enterText(find.byKey(const Key('report_reason_input')), 'Mengirimkan laporan palsu berulang kali');
    await tester.pump();
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pumpAndSettle();
    expect(submitted.length, 1);
    expect(submitted.single['target_identifier'], 'akun_spam_x');
    expect(submitted.single['target_user_id'], 'u_spam');
  });

  testWidgets('Lapor Akun dropdown shows Display Name, photo or blue/white default avatar, zero dividers, and caps at 5 items', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const validPng = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
    final api = ApiClient(
      client: MockClient((req) async {
        if (req.url.path == '/api/users/directory') {
          return http.Response(
            jsonEncode([
              {'id': 'u_01', 'username': 'vol_ahmad', 'display_name': 'Ahmad Relawan', 'avatar_data': validPng, 'is_self': false},
              {'id': 'u_02', 'username': 'admin_budi', 'display_name': 'Budi Admin', 'avatar_data': null, 'is_self': false},
              {'id': 'u_03', 'username': 'user_citra', 'display_name': 'Citra Dewi', 'avatar_data': null, 'is_self': false},
              {'id': 'u_04', 'username': 'user_dimas', 'display_name': 'Dimas Putra', 'avatar_data': null, 'is_self': false},
              {'id': 'u_05', 'username': 'user_eka', 'display_name': 'Eka Wijaya', 'avatar_data': null, 'is_self': false},
              {'id': 'u_06', 'username': 'user_fajar', 'display_name': 'Fajar Pratama', 'avatar_data': null, 'is_self': false},
              {'id': 'u_07', 'username': 'user_gita', 'display_name': 'Gita Lestari', 'avatar_data': null, 'is_self': false},
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    final auth = AuthSessionService(api: api)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'tok-drop',
        'user': {'id': 'u_self', 'username': 'wahibjosh', 'display_name': 'Wahib Josh', 'role': 'reporter', 'verified': true},
      });
    addTearDown(() {
      auth.dispose();
      api.dispose();
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReportAccountDialog(apiClient: api, authSession: auth),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('report_username_input')));
    await tester.pumpAndSettle();

    final dropdown = find.byKey(const Key('report_username_dropdown'));
    expect(dropdown, findsOneWidget);
    expect(find.descendant(of: dropdown, matching: find.byType(Divider)), findsNothing);
    expect(find.descendant(of: dropdown, matching: find.byType(InkWell)), findsNWidgets(5));
    expect(find.text('Ahmad Relawan'), findsOneWidget);
    expect(find.text('vol_ahmad'), findsNothing);
    expect(find.text('Budi Admin'), findsOneWidget);
    expect(find.text('Fajar Pratama'), findsNothing);
    expect(find.text('Gita Lestari'), findsNothing);

    final ahmadRow = find.byKey(const Key('report_username_option_vol_ahmad'));
    expect(find.descendant(of: ahmadRow, matching: find.byType(Image)), findsOneWidget);
    expect(find.descendant(of: ahmadRow, matching: find.byIcon(Icons.person_rounded)), findsNothing);

    final budiRow = find.byKey(const Key('report_username_option_admin_budi'));
    final budiAvatar = tester.widget<CommensysAvatar>(find.descendant(of: budiRow, matching: find.byType(CommensysAvatar)));
    expect(budiAvatar.backgroundColor, AppTokens.royalBlueAccent);
    expect(budiAvatar.iconColor, Colors.white);
    final budiIcon = tester.widget<Icon>(find.descendant(of: budiRow, matching: find.byIcon(Icons.person_rounded)));
    expect(budiIcon.color, Colors.white);

    await tester.tap(ahmadRow);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const Key('report_username_input'))).controller?.text, 'vol_ahmad');
  });
}
