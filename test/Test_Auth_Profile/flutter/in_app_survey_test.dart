import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:animations/animations.dart';
import 'package:commencys/app_shell.dart';
import 'package:commencys/main.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts/alerts_data_helper.dart';
import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/pipeline_event_merger.dart';
import 'package:commencys/shell/post_auth_greeting_curtain.dart';
import 'package:commencys/theme/app_theme.dart';
import 'package:commencys/widgets/auth/widgets/commensys_canvas_backdrop.dart';
import 'package:commencys/widgets/auth/widgets/cyan_aurora_card_surface.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/survey/in_app_survey_dialog.dart';
import 'package:commencys/widgets/survey/survey_option_row.dart';
import 'package:commencys/widgets/survey/survey_profession_step.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('AuthSession decodes survey object cleanly and ignores legacy mocks without survey keys', () {
    final legacy = AuthSession.fromApiPayload({
      'access_token': 'jwt.legacy',
      'user': {'id': 'u1', 'username': 'warga', 'display_name': 'Warga', 'role': 'reporter'},
    });
    expect(legacy.shouldPromptSurvey, isFalse);
    expect(legacy.surveyCompleted, isFalse);

    final pendingUser = AuthSession.fromApiPayload({
      'access_token': 'jwt.new',
      'user': {'id': 'u2', 'username': 'dokterbaru', 'display_name': 'Dr. Baru', 'role': 'reporter'},
      'survey': {'profession': '', 'interest_text': '', 'survey_completed': false, 'offer_opt_in': true},
    });
    expect(pendingUser.shouldPromptSurvey, isTrue);
    expect(pendingUser.surveyCompleted, isFalse);

    final emptySurveyFlag = AuthSession.fromApiPayload({
      'access_token': 'jwt.empty',
      'user': {'id': 'u3', 'username': 'baru', 'display_name': 'Baru', 'role': 'reporter'},
      'survey': {'profession': '', 'interest_text': '', 'survey_completed': true, 'offer_opt_in': true},
    });
    expect(emptySurveyFlag.shouldPromptSurvey, isTrue);
    expect(emptySurveyFlag.surveyCompleted, isFalse);
  });

  testWidgets('Unjoined user sees In-App Survey prompt, completes 2 steps, and updates offered ticket badge at 320px', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final calls = <String>[];
    Map<String, dynamic>? savedBody;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        final body = req.body.isNotEmpty ? jsonDecode(req.body) as Map<String, dynamic> : <String, dynamic>{};
        if (req.url.path == '/api/auth/login') {
          return http.Response(
            jsonEncode({
              'access_token': 'jwt.doc',
              'user': {'id': 'usr_doc_1', 'username': 'dr_baru', 'display_name': 'Dr. Baru', 'role': 'reporter', 'verified': true},
              'survey': {'profession': '', 'interest_text': '', 'survey_completed': false, 'offer_opt_in': true},
            }),
            200,
          );
        }
        if (req.url.path == '/api/auth/survey/preview') {
          return http.Response(jsonEncode({'detected_labels': ['Medis & Kesehatan']}), 200);
        }
        if (req.url.path == '/api/auth/survey') {
          savedBody = body;
          return http.Response(
            jsonEncode({
              'status': 'survey_saved',
              'user': {'id': 'usr_doc_1', 'username': 'dr_baru', 'display_name': 'Dr. Baru', 'role': 'reporter', 'verified': true},
              'survey': {
                'profession': body['profession'],
                'interest_text': body['interest_text'],
                'survey_completed': true,
                'offer_opt_in': body['offer_opt_in'] ?? true,
                'survey_profile': {'detected_labels': ['Medis & Kesehatan']},
              },
              'newly_offered_ticket_ids': ['inc_kaki_1'],
            }),
            200,
          );
        }
        if (req.url.path == '/api/incidents') {
          return http.Response(
            jsonEncode([
              {
                'id': 'inc_kaki_1',
                'title': 'Cedera Kaki di Tangga',
                'description': 'Membutuhkan pertolongan medis segera',
                'category': 'medical',
                'urgency': 'P2',
                'status': 'offered',
                'offered_to': 'usr_doc_1',
                'offered_to_list': ['usr_doc_1'],
                'latitude': -6.364,
                'longitude': 106.828,
                'location_source': 'gps',
                'survey_match': {'score': 0.82, 'band': 'strong', 'matched_profession': 'Dokter'},
              },
            ]),
            200,
          );
        }
        if (req.url.path.contains('/stats') || req.url.path.contains('/calendar')) {
          return http.Response('{}', 200);
        }
        return http.Response('[]', 200);
      }),
    );

    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'dr_baru', password: 'Password123!');
    expect(auth.currentSession?.shouldPromptSurvey, isTrue);

    await tester.pumpWidget(MaterialApp(home: AppShell(api: api, authSession: auth)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Pertanyaan 1 dari 2'), findsNothing);
    expect(find.text('Lewati'), findsNothing);
    expect(find.text('Apa profesi Anda saat ini?'), findsOneWidget);

    await tester.tap(find.text('Dokter'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('survey-primary-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Pertanyaan 2 dari 2'), findsNothing);
    expect(find.text('Bantuan seperti apa yang paling Anda minati?'), findsOneWidget);
    expect(find.textContaining('contoh cepat'), findsNothing);
    await tester.enterText(
      find.byKey(const Key('survey-interest-input')),
      'Saya ingin membantu orang ynag punya penyakit kaki',
    );
    await tester.pump();
    expect(find.textContaining('Fokus terdeteksi'), findsNothing);
    expect(find.text('Tawarkan tiket masuk yang cocok ke saya'), findsNothing);

    await tester.tap(find.byKey(const Key('survey-primary-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(savedBody?['profession'], 'Dokter');
    expect(savedBody?['interest_text'], 'Saya ingin membantu orang ynag punya penyakit kaki');
    expect(savedBody?['offer_opt_in'], isTrue);
    expect(auth.currentSession?.surveyCompleted, isTrue);
    expect(auth.currentSession?.shouldPromptSurvey, isFalse);
    expect(calls, contains('PUT /api/auth/survey'));

    // Also render HomeTicketDetailDialog with Recommended badge + Ambil button for offered recipient at 320px
    final inc = Incident.fromMap({
      'id': 'inc_kaki_1',
      'title': 'Cedera Kaki di Tangga',
      'category': 'medical',
      'urgency': 'P2',
      'status': 'offered',
      'offered_to': 'usr_doc_1',
      'offered_to_list': ['usr_doc_1'],
      'latitude': -6.364,
      'longitude': 106.828,
      'survey_match': {'score': 0.82, 'band': 'strong', 'matched_profession': 'Dokter', 'recommended': true},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeTicketDetailDialog(
            entry: HomeTicketEntry(incident: inc),
            userRole: 'volunteer',
            currentUserId: 'usr_doc_1',
            onDecision: (_) async {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_take_btn')), findsOneWidget);
    expect(tester.takeException(), isNull);

    auth.dispose();
    api.dispose();
  });

  testWidgets('Recommendation gating, WS caption merge, and /api/notifications API helpers behave cleanly', (tester) async {
    final baseInc = Incident.fromMap({
      'id': 'inc_low',
      'title': 'Kebakaran Gardu',
      'category': 'fire',
      'urgency': 'P1',
      'status': 'broadcast',
      'latitude': -6.364,
      'longitude': 106.828,
      'survey_match': {'score': 0.08, 'band': 'low', 'recommended': false, 'matched_profession': 'Dokter'},
    });
    expect(baseInc.isRecommended, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeTicketDetailDialog(
            entry: HomeTicketEntry(incident: baseInc),
            userRole: 'volunteer',
            currentUserId: 'usr_doc_1',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Not Recommended'), findsOneWidget);

    final merged = mergePipelineEvent(baseInc, {
      'type': 'incident.offered',
      'status': 'offered',
      'recommended': true,
      'notification_caption': 'Direkomendasikan untuk Dokter (85% · Cedera Kaki)',
      'survey_match': {'score': 0.85, 'band': 'strong', 'recommended': true, 'matched_profession': 'Dokter'},
    });
    expect(merged.isRecommended, isTrue);
    expect(merged.notificationCaption, 'Direkomendasikan untuk Dokter (85% · Cedera Kaki)');

    final filtered = mergeAndFilterIncidents(
      serverIncidents: [
        baseInc,
        merged.copyWith(id: 'inc_mid', surveyMatch: {'score': 0.50, 'recommended': true}),
        merged.copyWith(id: 'inc_top', surveyMatch: {'score': 0.90, 'recommended': true}),
      ],
      coherence: null,
      filter: 'recommended',
    );
    expect(filtered.map((e) => e.id).toList(), ['inc_top', 'inc_mid']);

    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/notifications') {
          expect(req.url.queryParameters['recommended_only'], 'true');
          return http.Response(jsonEncode({'unread_recommended_count': 1, 'items': []}), 200);
        }
        if (req.url.path.contains('/stats') || req.url.path.contains('/calendar')) {
          return http.Response('{}', 200);
        }
        return http.Response('[]', 200);
      }),
    );
    final notifs = await api.fetchPersonalizedNotifications(authorizationHeader: 'Bearer jwt', recommendedOnly: true);
    expect(notifs['unread_recommended_count'], 1);
    api.dispose();
  });

  testWidgets('CommencysApp hides Main Menu during Survey over navy backdrop, buffers Welcome fadeout, and opens Homepage tab', (tester) async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        final body = req.body.isNotEmpty ? jsonDecode(req.body) as Map<String, dynamic> : <String, dynamic>{};
        if (req.url.path == '/api/auth/register') {
          return http.Response(jsonEncode({'challenge_id': 'chl_reg_676767', 'email': 'warga@test.id'}), 201);
        }
        if (req.url.path == '/api/auth/verify-otp') {
          expect(body['otp_code'], '676767');
          return http.Response(
            jsonEncode({
              'access_token': 'jwt.reg676767',
              'user': {'id': 'u_67', 'username': 'warga67', 'display_name': 'Warga 67', 'role': 'reporter', 'verified': true},
              'survey': {'profession': '', 'interest_text': '', 'survey_completed': false, 'offer_opt_in': true},
            }),
            200,
          );
        }
        if (req.url.path == '/api/auth/survey') {
          return http.Response(
            jsonEncode({
              'status': 'survey_saved',
              'user': {'id': 'u_67', 'username': 'warga67', 'display_name': 'Warga 67', 'role': 'reporter', 'verified': true},
              'survey': {'profession': body['profession'], 'interest_text': body['interest_text'], 'survey_completed': true, 'offer_opt_in': true},
            }),
            200,
          );
        }
        if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
          return http.Response(
            jsonEncode({
              'user': {'id': 'u_67', 'username': 'warga67', 'display_name': body['display_name'], 'role': 'reporter', 'verified': true},
              'survey': {'profession': 'Dokter', 'interest_text': 'Pertolongan medis cedera', 'survey_completed': true, 'offer_opt_in': true},
            }),
            200,
          );
        }
        if (req.url.path.contains('/stats') || req.url.path.contains('/calendar')) {
          return http.Response('{}', 200);
        }
        return http.Response('[]', 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.register(username: 'warga67', phone: '+6281234567890', email: 'warga@test.id', password: 'Password99!');
    await auth.verifyOtp(identifier: 'chl_reg_676767', otpCode: '676767');

    await tester.pumpWidget(CommencysApp(authSession: auth));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Main menu & Map MUST be hidden while mandatory survey renders on navy backdrop.
    expect(find.byType(CommensysCanvasBackdrop), findsWidgets);
    expect(find.byType(AppShell), findsNothing);
    expect(find.text('Pertanyaan 1 dari 2'), findsNothing);
    expect(find.text('Lewati'), findsNothing);
    expect(tester.getSize(find.byKey(const Key('survey-primary-btn'))).width, lessThan(240));

    await tester.tap(find.text('Dokter'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('survey-primary-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    await tester.enterText(find.byKey(const Key('survey-interest-input')), 'Pertolongan medis cedera');
    await tester.pump();
    await tester.tap(find.byKey(const Key('survey-primary-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Final registration step: single-field Choose Username (auto-filled Display Name) before Welcome curtain
    expect(find.text('Choose Username'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, 'Warga 67');
    await tester.enterText(find.byKey(const Key('choose-username-input')), '');
    await tester.pump();
    await tester.tap(find.byKey(const Key('choose-username-submit-btn')));
    await tester.pump();
    expect(find.text('Display Name minimal 2 karakter.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('choose-username-input')), 'Warga Baru 67');
    await tester.pump();
    expect(find.text('Display Name minimal 2 karakter.'), findsNothing);
    await tester.tap(find.byKey(const Key('choose-username-submit-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));

    // Greeting curtain types 'Welcome, Warga Baru 67' and only runs buffer after last letter
    expect(find.byType(PostAuthGreetingCurtain), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('post-auth-greeting-text'))).data, 'Welcome, Warga Baru 67');
    expect(
      find.descendant(of: find.byType(PostAuthGreetingCurtain), matching: find.byType(CircularProgressIndicator)),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle();
    expect(find.byType(PostAuthGreetingCurtain), findsNothing);
    expect(find.byType(SosScreen), findsOneWidget);

    auth.dispose();
    api.dispose();
  });

  testWidgets('Survey places external field labels without border overlap, renders grey 13/400 counter in dark theme, and uses borderless Kembali button', (tester) async {
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((_) async => http.Response('{}', 200)));
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(body: Center(child: InAppSurveyDialog(authSession: auth, isDialogRoute: false))),
      ),
    );
    await tester.pumpAndSettle();

    final profLabelFinder = find.text('Atau tulis profesi lainnya');
    final profInputFinder = find.byKey(const Key('survey-profession-input'));
    expect(profLabelFinder, findsOneWidget);
    final profTf = tester.widget<TextField>(profInputFinder);
    expect(profTf.decoration?.labelText, isNull);
    expect(tester.getRect(profLabelFinder).bottom, lessThanOrEqualTo(tester.getRect(profInputFinder).top));

    await tester.tap(find.text('Keamanan / Satpam'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('survey-primary-btn')));
    await tester.pumpAndSettle();

    final interestLabelFinder = find.text('Deskripsi Minat Bantuan');
    final interestInputFinder = find.byKey(const Key('survey-interest-input'));
    expect(interestLabelFinder, findsOneWidget);
    final interestTf = tester.widget<TextField>(interestInputFinder);
    expect(interestTf.decoration?.labelText, isNull);
    expect(tester.getRect(interestLabelFinder).bottom, lessThanOrEqualTo(tester.getRect(interestInputFinder).top));

    await tester.enterText(interestInputFinder, 'Siaga medis 1');
    await tester.pump();
    expect(interestTf.decoration?.counterStyle?.color, const Color(0xFFCBD5E1));
    final counterFinder = find.text('13/400');
    expect(counterFinder, findsOneWidget);
    final counterWidget = tester.widget<Text>(counterFinder);
    expect(counterWidget.style?.color, const Color(0xFFCBD5E1));

    final backFinder = find.byKey(const Key('survey-back-btn'));
    expect(backFinder, findsOneWidget);
    expect(find.ancestor(of: find.text('Kembali'), matching: find.byType(OutlinedButton)), findsNothing);
    final backBtn = tester.widget<TextButton>(backFinder);
    expect(backBtn.style?.side?.resolve(<WidgetState>{}), anyOf(isNull, BorderSide.none));
    expect(tester.getRect(backFinder).height, greaterThanOrEqualTo(44.0));

    await tester.tap(backFinder);
    await tester.pumpAndSettle();
    expect(find.text('Apa profesi Anda saat ini?'), findsOneWidget);
  });

  testWidgets('Tapping profession options stays frameless without CyanAuroraCardSurface and keeps SurveyOptionRow rects jitter-free', (tester) async {
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((_) async => http.Response('{}', 200)));
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(body: Center(child: InAppSurveyDialog(authSession: auth, isDialogRoute: false))),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CyanAuroraCardSurface), findsNothing);
    final stepElement = tester.element(find.byType(SurveyProfessionStepView));
    final inputElement = tester.element(find.byKey(const Key('survey-profession-input')));
    final switcherFinder = find.byType(PageTransitionSwitcher);
    final optionFinder = find.byType(SurveyOptionRow);
    final initialRects = [for (var i = 0; i < 4; i++) tester.getRect(optionFinder.at(i))];

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(optionFinder.first));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(optionFinder.at(1)));
    await tester.pump(const Duration(milliseconds: 50));

    void expectNoTransitionResetOrJitter() {
      expect(find.byType(CyanAuroraCardSurface), findsNothing);
      expect(identical(tester.element(find.byType(SurveyProfessionStepView)), stepElement), isTrue);
      expect(identical(tester.element(find.byKey(const Key('survey-profession-input'))), inputElement), isTrue);
      expect(find.descendant(of: switcherFinder, matching: find.byType(SurveyProfessionStepView)), findsOneWidget);
      final sharedAxisFinder = find.descendant(of: switcherFinder, matching: find.byType(SharedAxisTransition));
      expect(sharedAxisFinder, findsOneWidget);
      final sat = tester.widget<SharedAxisTransition>(sharedAxisFinder);
      expect(sat.animation.value, 1.0);
      expect(sat.secondaryAnimation.value, 0.0);
      expect(sat.animation.isAnimating, isFalse);
      expect(sat.secondaryAnimation.isAnimating, isFalse);
      for (var i = 0; i < 4; i++) {
        final rect = tester.getRect(optionFinder.at(i));
        expect((rect.top - initialRects[i].top).abs(), lessThan(0.01));
        expect((rect.height - initialRects[i].height).abs(), lessThan(0.01));
        expect((rect.width - initialRects[i].width).abs(), lessThan(0.01));
      }
    }

    for (final label in ['Dokter', 'Perawat / Medis', 'Pemadam / SAR']) {
      await tester.tap(find.text(label));
      for (final ms in [16, 80, 160, 320]) {
        await tester.pump(Duration(milliseconds: ms));
        expectNoTransitionResetOrJitter();
      }
    }
    await mouse.removePointer();
  });
}
