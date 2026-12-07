import 'dart:convert';

import 'package:commencys/main.dart';
import 'package:commencys/screens/auth/auth_splash_view.dart';
import 'package:commencys/screens/settings_screen.dart';
import 'package:commencys/screens/settings/settings_profile_overlay.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/account/account_dialog.dart';
import 'package:commencys/widgets/account/report_account_dialog.dart';
import 'package:commencys/widgets/auth/widgets/cyan_aurora_card_surface.dart';
import 'package:commencys/widgets/hud/hud_profile_actions.dart';
import 'package:commencys/widgets/profile/profile_motion.dart';
import 'package:commencys/widgets/settings/settings_sheet.dart';
import 'package:commencys/widgets/sos/sos_account_modal.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _StubLocation extends LocationService {
  @override
  Future<LocationPermission> permissionStatus() async => LocationPermission.whileInUse;
  @override
  Future<bool> serviceEnabled() async => true;
}

Future<(ApiClient, AuthSessionService)> _signedInFixture() async {
  final api = ApiClient(
    baseUrl: 'http://127.0.0.1:8000',
    client: MockClient((req) async {
      if (req.url.path == '/api/auth/login') {
        return http.Response(jsonEncode({
          'access_token': 'tok-ui',
          'user': {
            'id': 'usr_ui_1', 'username': 'nadia_md', 'display_name': 'dr. Nadia',
            'role': 'volunteer', 'verified': true, 'email': 'nadia@example.edu',
            'created_at': '2026-05-01T08:00:00Z', 'avatar_color': '#1D4ED8',
          },
          'survey': {'profession': 'Dokter', 'interest_text': 'Triase kaki & cedera lapangan', 'survey_completed': true},
        }), 200);
      }
      return http.Response('[]', 200);
    }),
  );
  final auth = AuthSessionService(api: api, inMemoryOnly: true);
  await auth.signIn(username: 'nadia_md', password: 'pw');
  return (api, auth);
}

void main() {
  testWidgets('DESIGN_PROFILEPAGE eliminates dark charcoal boxes & enforces pure white borderless filled icons', (tester) async {
    final (api, auth) = await _signedInFixture();
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(
      home: Stack(
        children: [
          SettingsScreen(location: _StubLocation(), authSession: auth, api: api),
          Positioned(top: 10, left: 10, child: SizedBox(height: 92, child: HudProfileActions(isSidebarOpen: true, onAccountTap: () {}, onSettingsTap: () {}, onToggleSidebar: () {}))),
        ],
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Personal Info'), findsOneWidget);
    expect(find.byIcon(Icons.battery_full), findsNothing);
    expect(tester.widget<Icon>(find.byIcon(Icons.work_rounded)).color, AppTokens.royalBlueAccent);
    expect(tester.widget<Icon>(find.byIcon(Icons.favorite_rounded)).color, AppTokens.navyCanvasMid);
    expect(tester.widget<Icon>(find.byIcon(Icons.calendar_today_rounded)).color, AppTokens.seaCanvasBottom);
    expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
    expect(tester.widget<Icon>(find.byIcon(Icons.edit_rounded).last).color, Colors.white);
    final profileCardAvatarIcon = tester.widget<Icon>(
      find.descendant(of: find.byKey(const Key('settings_avatar_edit_btn')), matching: find.byIcon(Icons.person_rounded)),
    );
    expect(profileCardAvatarIcon.color, AppTokens.royalBlueAccent);
    for (final ic in tester.widgetList<Icon>(find.descendant(of: find.byType(HudProfileActions), matching: find.byIcon(Icons.person_rounded)))) {
      expect(ic.color, Colors.white);
    }
    expect(find.text('Account Info'), findsNothing);
    expect(find.text('Survey Profesi & Minat'), findsNothing);
    expect(find.text('Server & Sinkronisasi'), findsNothing);
    expect(find.text('Izin Lokasi'), findsNothing);
    expect(find.text('Bahasa Indonesia aktif. Bahasa lain belum tersedia.'), findsNothing);
    expect(find.byKey(const Key('settings_sign_out_btn')), findsOneWidget);
    expect(tester.widget<Icon>(find.byIcon(Icons.logout_rounded)).color, const Color(0xFFDC2626));
    expect(find.text('Keluar'), findsNothing);
    expect(find.byKey(const Key('open_phone_dummy_home_btn')), findsNothing);
    expect(find.byKey(const Key('settings_widget_switch')), findsNothing);

    final prohibited = <Color>{
      const Color(0xFF000000), const Color(0xFF161B22), const Color(0xFF1F2328),
      const Color(0xFF0E131C), const Color(0xFF0D121B),
    };
    for (final c in tester.widgetList<Container>(find.byType(Container))) {
      final deco = c.decoration;
      expect(prohibited.contains(c.color), isFalse);
      if (deco is BoxDecoration) expect(prohibited.contains(deco.color), isFalse);
    }

    // SettingsSheet & ReportAccountDialog also eliminate #0E131C / #161B22
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SettingsSheet(isSoundOn: true, onSoundChanged: (_) {}, authSession: auth, apiClient: api),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(find.byIcon(Icons.notifications_rounded)).color, Colors.white);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ReportAccountDialog(apiClient: api, authorizationHeader: 'Bearer tok-ui'))));
    await tester.pumpAndSettle();
    expect(find.byType(CyanAuroraCardSurface), findsNothing);
    expect(tester.widget<Icon>(find.byIcon(Icons.flag_rounded)).color, AppTokens.navyCanvasTop);
    expect(tester.widget<Icon>(find.byIcon(Icons.send_rounded)).color, AppTokens.navyCanvasTop);
    expect(tester.widget<Text>(find.text('Laporkan Akun')).style?.color, Colors.black);
    expect(tester.widget<Text>(find.text('Batal')).style?.color, Colors.black);
    expect(tester.widget<Text>(find.text('Kirim')).style?.color, Colors.black);
    expect(find.text('0/200'), findsOneWidget);
  });

  testWidgets('Profile Genie motion transitions smoothly across edit overlay, accordions, AccountDialog & honors reducedMotion', (tester) async {
    final (api, auth) = await _signedInFixture();
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: ElevatedButton(
            onPressed: () => showSettingsProfileEditorDialog(ctx, authSession: auth, api: api),
            child: const Text('Open Editor'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open Editor'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(find.byType(SosSettingsModal), findsOneWidget);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('danger_toggle_password')));
    expect(find.text('Danger Zone'), findsNothing);
    expect(find.byIcon(Icons.warning_rounded), findsNothing);
    expect(find.byType(CyanAuroraCardSurface), findsNothing);
    final pwdRect = tester.getRect(find.byKey(const Key('danger_toggle_password')));
    final delRect = tester.getRect(find.byKey(const Key('danger_toggle_delete')));
    expect(pwdRect.left, lessThan(delRect.left));
    expect((pwdRect.top - delRect.top).abs(), lessThan(4.0));
    expect((pwdRect.width - delRect.width).abs(), lessThanOrEqualTo(2.0));
    await tester.tap(find.byKey(const Key('danger_toggle_password')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('verify_current_pwd_submit')), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('edit_profile_close_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_close_btn')));
    await tester.pumpAndSettle();
    expect(find.byType(SosSettingsModal), findsNothing);

    // Reduced-motion mode resolves immediately with zero stuck animations
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Scaffold(
          body: AccountDialog(onClose: () {}, authSession: auth, apiClient: api),
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('Profil Pengguna'), findsOneWidget);
    expect(find.text('Laporkan Akun Mencurigakan'), findsNothing);
  });

  testWidgets('Profile views stay overflow-free across 320px, 768px & 1280px with >= 44px touch targets', (tester) async {
    final (api, auth) = await _signedInFixture();
    addTearDown(() { auth.dispose(); api.dispose(); });

    for (final width in [320.0, 768.0, 1280.0]) {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await tester.pumpWidget(MaterialApp(
        home: SettingsScreen(location: _StubLocation(), authSession: auth, api: api),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'SettingsScreen overflow at width $width');

      expect(find.byKey(const Key('settings_edit_profile_btn')), findsNothing);
      expect(find.byKey(const Key('settings_report_account_btn')), findsNothing);
      final avatarEditRect = tester.getRect(find.byKey(const Key('settings_avatar_edit_btn')));
      expect(avatarEditRect.height, greaterThanOrEqualTo(44.0));
      final signOutRect = tester.getRect(find.byKey(const Key('settings_sign_out_btn')));
      expect(signOutRect.height, greaterThanOrEqualTo(44.0));
      expect(find.byKey(const Key('settings_widget_toggle_row')), findsNothing);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          backgroundColor: AppTokens.navyCanvasTop,
          body: SingleChildScrollView(child: SosAccountModal(onBack: () {}, onEditProfile: () {}, onSignOut: () {}, authSession: auth)),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'SosAccountModal overflow at width $width');
      expect(find.byType(ProfileGenieReveal), findsWidgets);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('Personal Info hides Keluar & Dummy Widget box and instant logout plays intro landing to sign in', (tester) async {
    final (api, auth) = await _signedInFixture();
    addTearDown(() { auth.dispose(); api.dispose(); });
    var signedOutCalled = false;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        location: _StubLocation(),
        authSession: auth,
        api: api,
        onSignedOut: () => signedOutCalled = true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_widget_switch')), findsNothing);
    expect(find.text('Keluar'), findsNothing);
    expect(find.byKey(const Key('open_phone_dummy_home_btn')), findsNothing);

    await tester.tap(find.byKey(const Key('settings_sign_out_btn')));
    await tester.pump();
    expect(auth.currentSession, isNull);
    await tester.pumpAndSettle();
    expect(signedOutCalled, isTrue);

    // Full app gate: logging out immediately clears session and replays Splash -> Welcome -> Sign in
    final slowApi = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/logout' || req.url.path == '/api/presence/offline') {
          await Future<void>.delayed(const Duration(milliseconds: 800));
        }
        return http.Response('{}', 200);
      }),
    );
    final gateAuth = AuthSessionService(api: slowApi, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        accessToken: 'tok-josh',
        userId: 'usr_wahibjosh',
        username: 'wahibjosh',
        displayName: 'Wahib Josh',
        role: 'reporter',
        roleOrDefault: 'reporter',
        verified: true,
      );
    addTearDown(() { gateAuth.dispose(); slowApi.dispose(); });

    await tester.pumpWidget(CommencysApp(
      authSession: gateAuth,
      initialRoute: '/settings',
      bootstrapTimeout: const Duration(milliseconds: 50),
    ));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_sign_out_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_sign_out_btn')));
    await tester.pump();

    expect(gateAuth.currentSession, isNull);
    expect(find.byType(AuthSplashView), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to Commensys'), findsOneWidget);
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsWidgets);
  });
}
