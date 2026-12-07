import 'dart:convert';

import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/screens/search_users/search_users_screen.dart';
import 'package:commencys/screens/settings/settings_personal_info_card.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/social/social_link_validation.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/auth/widgets/commensys_canvas_backdrop.dart';
import 'package:commencys/widgets/auth/widgets/cyan_aurora_card_surface.dart';
import 'package:commencys/widgets/profile/beveled_interest_chips.dart';
import 'package:commencys/widgets/profile/social_media_logo_row.dart';
import 'package:commencys/widgets/sos/home/ticket_pile/ticket_reporter_profile_data.dart';
import 'package:commencys/widgets/sos/home/ticket_pile/ticket_reporter_profile_view.dart';
import 'package:commencys/widgets/sos/sos_account_modal.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';
import 'package:commencys/widgets/survey/in_app_survey_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('Social link client validators reject unsafe schemes/domains and canonicalize official URLs', () {
    expect(validateLinkedInInput('javascript:alert(1)').valid, isFalse);
    expect(validateLinkedInInput('http://www.linkedin.com/in/test').valid, isFalse);
    expect(validateLinkedInInput('https://evil.com/in/test').valid, isFalse);
    expect(validateLinkedInInput('https://www.linkedin.com/in/budi-santoso').normalized, 'https://www.linkedin.com/in/budi-santoso');

    expect(validateFacebookInput('http://facebook.com/budi').valid, isFalse);
    expect(validateFacebookInput('https://evil.com/budi').valid, isFalse);
    expect(validateFacebookInput('https://www.facebook.com/budi.santoso').normalized, 'https://www.facebook.com/budi.santoso');

    expect(canonicalSocialLaunchUrl('instagram', 'warga.siaga'), 'https://www.instagram.com/warga.siaga/');
    expect(canonicalSocialLaunchUrl('linkedin', 'https://www.linkedin.com/in/warga'), 'https://www.linkedin.com/in/warga');
    expect(canonicalSocialLaunchUrl('facebook', 'https://www.facebook.com/warga'), 'https://www.facebook.com/warga');
    expect(canonicalSocialLaunchUrl('linkedin', 'javascript:alert(1)'), isNull);
  });

  testWidgets('Search Users adopts Commensys blue canvas backdrop with white typography', (tester) async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async => http.Response('{"items":[],"total":0}', 200)),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        userId: 'usr_1',
        username: 'warga1',
        displayName: 'Warga Satu',
        role: 'volunteer',
        roleOrDefault: 'volunteer',
        verified: true,
        accessToken: 'tok_1',
      );
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(home: SearchUsersScreen(api: api, authSession: auth)));
    await tester.pumpAndSettle();

    expect(find.byType(CommensysCanvasBackdrop), findsOneWidget);
    final title = tester.widget<Text>(find.byKey(const Key('search_users_title')));
    expect(title.style?.color, Colors.white);
  });

  testWidgets('Auth vertical slices and Survey strip CyanAuroraCardSurface and render frameless white-on-blue', (tester) async {
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((_) async => http.Response('{}', 200)));
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(() { auth.dispose(); api.dispose(); });

    for (final step in [
      AuthStep.signIn,
      AuthStep.signUp,
      AuthStep.forgotPassword,
      AuthStep.checkEmail,
      AuthStep.chooseNewPassword,
      AuthStep.verifyCurrentPassword,
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: AuthScreen(authSession: auth, initialStep: step, onAuthenticated: () {}),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(CyanAuroraCardSurface), findsNothing, reason: 'Step $step must not use CyanAuroraCardSurface');
      expect(find.byType(CommensysCanvasBackdrop), findsWidgets);
    }

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: InAppSurveyDialog(authSession: auth, isDialogRoute: true),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CyanAuroraCardSurface), findsNothing);
    expect(find.byType(CommensysCanvasBackdrop), findsWidgets);
  });

  testWidgets('Minat renders as beveled white + blue font chips across Profile, Settings, and My Account', (tester) async {
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((_) async => http.Response('{}', 200)));
    const session = AuthSession(
      userId: 'usr_chip',
      username: 'chipuser',
      displayName: 'Chip User',
      role: 'volunteer',
      roleOrDefault: 'volunteer',
      verified: true,
      profession: 'Dokter',
      interestText: 'Pertolongan Pertama, Evakuasi Medis',
      linkedin: 'https://www.linkedin.com/in/chip-user',
      accessToken: 'tok_chip',
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true)..sessionNotifier.value = session;
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                SettingsPersonalInfoCard(service: auth, session: session),
                SosAccountModal(onBack: () {}, authSession: auth),
                TicketReporterProfileView(
                  profile: const TicketReporterProfileData(
                    identityKey: 'usr_peer',
                    userId: 'usr_peer',
                    displayName: 'Peer Relawan',
                    interestText: 'Logistik, Evakuasi',
                    linkedin: 'https://www.linkedin.com/in/peer-relawan',
                  ),
                  onMuteChanged: (_) {},
                  onBlockCallChanged: (_) {},
                  onBack: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chips = tester.widgetList<BeveledInterestChip>(find.byType(BeveledInterestChip)).toList();
    expect(chips.length, greaterThanOrEqualTo(6));
    expect(find.text('Pertolongan Pertama'), findsNWidgets(2));
    expect(find.text('Logistik'), findsOneWidget);
    final sampleText = tester.widget<Text>(find.descendant(of: find.byType(BeveledInterestChip).first, matching: find.byType(Text)));
    expect(sampleText.style?.color, AppTokens.royalBlueAccent);
    expect(find.byType(SocialMediaLogoRow), findsNWidgets(3));
  });

  testWidgets('SocialMediaLogoRow renders grey untappable defaults and colorful tappable links when filled', (tester) async {
    final launched = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialMediaLogoRow(
            linkedin: 'https://www.linkedin.com/in/budi-santoso',
            instagram: '',
            facebook: null,
            onOpenUrl: (p, u) async {
              launched.add((p, u));
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('social_logo_linkedin_active')), findsOneWidget);
    expect(find.byKey(const Key('social_logo_instagram_inactive')), findsOneWidget);
    expect(find.byKey(const Key('social_logo_facebook_inactive')), findsOneWidget);
    expect(find.byKey(const Key('social_logo_btn_linkedin')), findsOneWidget);
    expect(find.byKey(const Key('social_logo_btn_instagram')), findsNothing);
    expect(find.byKey(const Key('social_logo_btn_facebook')), findsNothing);

    await tester.tap(find.byKey(const Key('social_logo_btn_linkedin')));
    await tester.pump();
    expect(launched, [('linkedin', 'https://www.linkedin.com/in/budi-santoso')]);
  });

  testWidgets('Edit Profile Social Media segment validates and saves LinkedIn, Instagram, Facebook', (tester) async {
    Map<String, dynamic>? sentPatch;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
          sentPatch = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'user': {
                'id': 'usr_s1',
                'username': 'social_u',
                'display_name': sentPatch?['display_name'] ?? 'Social U',
                'role': 'volunteer',
                'verified': true,
                'linkedin': sentPatch?['linkedin'] ?? '',
                'instagram': sentPatch?['instagram'] ?? '',
                'facebook': sentPatch?['facebook'] ?? '',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        userId: 'usr_s1',
        username: 'social_u',
        displayName: 'Social U',
        role: 'volunteer',
        roleOrDefault: 'volunteer',
        verified: true,
        accessToken: 'tok_s1',
      );
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: AppTokens.navyCanvasTop,
          body: SingleChildScrollView(
            child: SosSettingsModal(authSession: auth, api: api, onBack: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('edit_profile_social_media_section')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('edit_profile_linkedin')), 'https://www.linkedin.com/in/warga-siaga');
    await tester.enterText(find.byKey(const Key('edit_profile_instagram')), 'https://www.instagram.com/warga.siaga/');
    await tester.enterText(find.byKey(const Key('edit_profile_facebook')), 'https://www.facebook.com/warga.siaga');
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('edit_profile_save_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
    await tester.pumpAndSettle();

    expect(sentPatch?['linkedin'], 'https://www.linkedin.com/in/warga-siaga');
    expect(sentPatch?['instagram'], 'warga.siaga');
    expect(sentPatch?['facebook'], 'https://www.facebook.com/warga.siaga');
    expect(auth.currentSession?.linkedin, 'https://www.linkedin.com/in/warga-siaga');
    expect(auth.currentSession?.instagram, 'warga.siaga');
    expect(auth.currentSession?.facebook, 'https://www.facebook.com/warga.siaga');
  });
}
