import 'dart:convert';

import 'package:commencys/main.dart';
import 'package:commencys/screens/auth/auth_magic_link_helper.dart';
import 'package:commencys/screens/auth/username_suggestion_helper.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/widgets/auth/auth_form_widgets.dart';
import 'package:commencys/widgets/auth/choose_username_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('generateSuggestedDisplayName formats Title Case suggestions cleanly', () {
    expect(
      generateSuggestedDisplayName(username: 'varsi_kurniawan', email: 'varsikurniawan@gmail.com'),
      'Varsi Kurniawan',
    );
    expect(
      generateSuggestedDisplayName(displayName: '', username: '', email: 'reyhan.batara+test@gmail.com'),
      'Reyhan Batara Test',
    );
    expect(
      generateSuggestedDisplayName(displayName: 'camelCaseUser'),
      'Camel Case User',
    );
    expect(parseMagicResetLink(Uri.parse('https://app.commensys.my.id/auth?mode=reset-password&reset_token=abc123&email=varsi%40gmail.com'))?.token, 'abc123');
    expect(parseMagicResetLink(Uri.parse('https://app.commensys.my.id/auth?mode=other&reset_token=abc123')), isNull);
  });

  testWidgets('ChooseUsernameView auto-fills Display Name before user edits and submits cleanly', (tester) async {
    String? savedDisplayName;
    final api = ApiClient(
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(jsonEncode({
            'access_token': 'tok-cu-1',
            'token_type': 'bearer',
            'user': {
              'id': 'u_cu_1',
              'username': 'varsi_kurniawan',
              'display_name': 'varsi_kurniawan',
              'email': 'varsikurniawan@gmail.com',
              'role': 'reporter',
              'verified': true,
            },
            'survey': {'survey_completed': true},
          }), 200);
        }
        if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          savedDisplayName = body['display_name'] as String?;
          return http.Response(jsonEncode({
            'user': {
              'id': 'u_cu_1',
              'username': 'varsi_kurniawan',
              'display_name': savedDisplayName,
              'email': 'varsikurniawan@gmail.com',
              'role': 'reporter',
              'verified': true,
            },
          }), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(() { auth.dispose(); api.dispose(); });
    await auth.signIn(username: 'varsi_kurniawan', password: 'Password99!');

    var completed = false;
    await tester.pumpWidget(MaterialApp(
      home: ChooseUsernameView(authSession: auth, onCompleted: () => completed = true),
    ));
    await tester.pump();

    final tf = tester.widget<TextField>(find.descendant(
      of: find.byKey(const Key('choose-username-input')),
      matching: find.byType(TextField),
    ));
    expect(tf.controller?.text, 'Varsi Kurniawan');

    await tester.tap(find.byKey(const Key('choose-username-submit-btn')));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(savedDisplayName, 'Varsi Kurniawan');
  });

  testWidgets('Magic link opens Choose New Password directly, blocks password reuse without dropping token, then lands on Sign in', (tester) async {
    final calls = <String>[];
    final api = ApiClient(
      client: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/api/auth/password/validate-token') {
          return http.Response(jsonEncode({'valid': true, 'email': 'varsikurniawan@gmail.com'}), 200);
        }
        if (req.url.path == '/api/auth/password/reset') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (body['new_password'] == 'SandiLama#2025') {
            return http.Response(
              jsonEncode({'detail': 'Password baru tidak boleh sama dengan password yang pernah digunakan.'}),
              400,
            );
          }
          expect(body['token'], 'magic_tok_64_valid');
          return http.Response(jsonEncode({'status': 'password_reset_complete'}), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(CommencysApp(
      authSession: auth,
      initialUriOverride: Uri.parse(
        'https://api.commensys.my.id/auth?mode=reset-password&reset_token=magic_tok_64_valid&email=varsikurniawan%40gmail.com',
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('Change Password'), findsOneWidget);
    expect(calls, contains('GET /api/auth/password/validate-token'));

    await tester.enterText(find.byType(TextField).at(0), 'SandiLama#2025');
    await tester.enterText(find.byType(TextField).at(1), 'SandiLama#2025');
    await tester.pump();
    await tester.tap(find.widgetWithText(AuthActionButton, 'Done'));
    await tester.pumpAndSettle();
    expect(find.textContaining('pernah digunakan'), findsOneWidget);
    expect(find.text('Change Password'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'SandiBaruKuat#2026');
    await tester.enterText(find.byType(TextField).at(1), 'SandiBaruKuat#2026');
    await tester.pump();
    await tester.tap(find.widgetWithText(AuthActionButton, 'Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('Sign in'), findsNWidgets(2));
    expect(find.text('Password has been changed'), findsOneWidget);
  });

  testWidgets('Expired magic link falls back cleanly to Forgot Password with error notice', (tester) async {
    final api = ApiClient(
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/password/validate-token') {
          return http.Response(jsonEncode({'detail': 'Tautan pemulihan tidak valid atau sudah kedaluwarsa.'}), 400);
        }
        return http.Response('{}', 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(CommencysApp(
      authSession: auth,
      initialUriOverride: Uri.parse(
        'https://api.commensys.my.id/auth?mode=reset-password&reset_token=expired_tok&email=varsikurniawan%40gmail.com',
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('Forgot Password'), findsOneWidget);
    expect(find.textContaining('kedaluwarsa'), findsOneWidget);
  });
}
