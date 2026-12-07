import 'dart:convert';

import 'package:commencys/screens/auth/auth_actions.dart';
import 'package:commencys/screens/settings/settings_profile_card.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/profile_validation.dart';
import 'package:commencys/widgets/auth/auth_sign_up_view.dart';
import 'package:commencys/widgets/sos/home/stats/home_activity_stats_section.dart';
import 'package:commencys/widgets/sos/home/stats/home_stat_models.dart';
import 'package:commencys/widgets/sos/sos_account_modal.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('validateIndonesianPhoneInput enforces mandatory +62 and blocks injection', () {
    expect(validateIndonesianPhoneInput('').valid, isFalse);
    expect(validateIndonesianPhoneInput('+62').valid, isFalse);
    expect(validateIndonesianPhoneInput('+15551234567').valid, isFalse);
    expect(validateIndonesianPhoneInput('<script>08123456789</script>').valid, isFalse);
    expect(validateIndonesianPhoneInput('08123456789\u202e').valid, isFalse);
    expect(validateIndonesianPhoneInput('0812-3456-7890').normalized, '+6281234567890');
    expect(validateIndonesianPhoneInput('62 813 1111 2222').normalized, '+6281311112222');
    expect(validateSignUpInputs(username: 'warga', phone: '+15551234567', email: 'a@b.id', password: 'Password9!', confirmPassword: 'Password9!'), contains('+62'));
    expect(validateSignUpInputs(username: 'warga', phone: '<script>08123456</script>', email: 'a@b.id', password: 'Password9!', confirmPassword: 'Password9!'), isNotNull);
  });

  testWidgets('AuthSignUpView omits phone field & registers directly with name, email, and password', (tester) async {
    String? sentEmail;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/register') {
          sentEmail = (jsonDecode(req.body) as Map<String, dynamic>)['email'] as String?;
          return http.Response(jsonEncode({'status': 'otp_sent', 'identifier': sentEmail}), 201);
        }
        return http.Response('{}', 404);
      }),
    );
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(auth.dispose);

    final nameC = TextEditingController();
    final phoneC = TextEditingController();
    final emailC = TextEditingController();
    final pwdC = TextEditingController();
    final cfmC = TextEditingController();
    addTearDown(() { nameC.dispose(); phoneC.dispose(); emailC.dispose(); pwdC.dispose(); cfmC.dispose(); });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AuthSignUpView(
            nameController: nameC, phoneController: phoneC, emailController: emailC,
            passwordController: pwdC, confirmPasswordController: cfmC,
            onSignUp: () {}, onSwitchToSignIn: () {},
          ),
        ),
      ),
    ));
    await tester.pump();

    expect(find.byKey(const Key('sign_up_phone_field')), findsNothing);
    expect(find.text('No. Telepon (+62 Wajib)'), findsNothing);
    expect(validateSignUpInputs(username: 'warga_id', email: 'warga.id@commensys.id', password: 'Password99!', confirmPassword: 'Password99!'), isNull);

    final outcome = await performSignUpWithMeta(
      sessionService: auth, username: 'warga_id',
      email: 'warga.id@commensys.id', password: 'Password99!',
    );
    expect(outcome.error, isNull);
    expect(sentEmail, 'warga.id@commensys.id');
  });

  testWidgets('Profile Edit, Personal Info & Account hide No. Telepon while saving display name and interest cleanly', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(() { tester.view.resetPhysicalSize(); tester.view.resetDevicePixelRatio(); });

    String? patchedName;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(jsonEncode({
            'access_token': 'tok-p4',
            'user': {'id': 'u_p4', 'username': 'budi_id', 'display_name': 'Budi Santoso', 'role': 'volunteer', 'phone': '', 'verified': true, 'created_at': '2026-06-01T00:00:00Z'},
            'survey': {'profession': 'Dokter', 'interest_text': 'Pertolongan pertama', 'survey_completed': true},
          }), 200);
        }
        if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          patchedName = b['display_name'] as String?;
          return http.Response(jsonEncode({
            'user': {'id': 'u_p4', 'username': 'budi_id', 'display_name': patchedName, 'role': 'volunteer', 'phone': '', 'verified': true, 'created_at': '2026-06-01T00:00:00Z'},
            'survey': {'profession': b['profession'], 'interest_text': b['interest_text'], 'survey_completed': true},
          }), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(auth.dispose);
    await auth.signIn(username: 'budi_id', password: 'pw');

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SosSettingsModal(isSoundOn: true, onSoundToggled: (_) {}, onBack: () {}, authSession: auth, api: api),
        ),
      ),
    ));

    expect(find.text('Edit Profile'), findsOneWidget);
    expect(find.text('Setting'), findsNothing);
    expect(find.text('Edit @budi_id Profile'), findsNothing);
    expect(find.text('Ubah Foto'), findsNothing);
    expect(find.text('ID +62 Wajib'), findsNothing);
    expect(find.text('Profesi'), findsNothing);
    expect(find.byKey(const Key('edit_profile_profession')), findsNothing);
    expect(find.byKey(const Key('edit_profile_phone')), findsNothing);
    expect(find.text('No. Telepon'), findsNothing);
    expect(find.text('Minat / Deskripsi'), findsOneWidget);
    final backBtn = tester.widget<IconButton>(find.byKey(const Key('edit_profile_close_btn')));
    expect((backBtn.icon as Icon).icon, Icons.arrow_back_rounded);
    expect((backBtn.icon as Icon).size, 22.0);
    expect(backBtn.style?.backgroundColor?.resolve(const {}), Colors.transparent);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    final saveSize = tester.getSize(find.byKey(const Key('edit_profile_save_btn')));
    expect(saveSize.width, lessThan(200));

    await tester.enterText(find.byKey(const Key('edit_profile_display_name')), 'Budi Siaga');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('edit_profile_save_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
    await tester.pumpAndSettle();
    expect(patchedName, 'Budi Siaga');

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              SettingsProfileCard(authSession: auth, onEditProfile: () {}, api: api),
              SosAccountModal(authSession: auth, onEditProfile: () {}, onSignOut: () {}, onBack: () {}),
              HomeActivityStatsSection(
                data: parseHomeStatsData({
                  'user_summary': {'id': 'u_p4', 'username': 'budi_id', 'display_name': 'Budi Siaga', 'role': 'volunteer', 'profession': 'Dokter', 'verified': true},
                  'total_activities': 1, 'overall_completion_pct': 100,
                }),
                onRefresh: () {},
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('No. Telepon'), findsNothing);
    expect(find.text('Tren Bulan ini'), findsOneWidget);
    expect(find.text('Kejadian'), findsOneWidget);
    expect(find.text('Laporan Saya'), findsOneWidget);
    expect(find.text('Aksi Relawan'), findsOneWidget);
    expect(find.text('Selesai'), findsNWidgets(2));
    expect(find.byKey(const Key('home_stats_user_attr')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
