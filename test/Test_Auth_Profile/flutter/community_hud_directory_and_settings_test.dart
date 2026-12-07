import 'dart:convert';
import 'dart:io';

import 'package:commencys/models/directory_member.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/widgets/category_selector.dart';
import 'package:commencys/widgets/directory/directory_member_card.dart';
import 'package:commencys/widgets/directory/directory_member_detail_card.dart';
import 'package:commencys/widgets/directory/directory_skeleton_list.dart';
import 'package:commencys/widgets/sos/community_directory_panel.dart';
import 'package:commencys/widgets/sos/sos_drawer_fields.dart';
import 'package:commencys/widgets/sos/sos_form_drawer.dart';
import 'package:commencys/widgets/sos/overlays/sos_fullscreen_overlay.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';
import 'package:commencys/widgets/sos/sos_top_left_dock.dart';
import 'package:commencys/widgets/sos/sos_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Widget _harness(Widget child) {
  return MaterialApp(
    home: MediaQuery(
      data: const MediaQueryData(
        size: Size(1280, 900),
        textScaler: TextScaler.linear(0.75),
      ),
      child: Scaffold(body: SizedBox.expand(child: child)),
    ),
  );
}

void main() {
  group('INT09 Commensys HUD, Category & Form Slices', () {
    testWidgets(
      'QuickCategorySelector renders 4 domain craters & switches selection',
      (tester) async {
        String? picked = 'Medis';
        await tester.pumpWidget(
          _harness(
            Center(
              child: StatefulBuilder(
                builder: (context, setState) => QuickCategorySelector(
                  selectedCategory: picked,
                  onCategoryChanged: (val) => setState(() => picked = val),
                ),
              ),
            ),
          ),
        );

        expect(find.byType(InkWell), findsNWidgets(4));
        await tester.tap(find.byType(InkWell).at(2)); // Keamanan
        await tester.pump();
        expect(picked, 'Keamanan');

        await tester.tap(find.byType(InkWell).at(3)); // Kecelakaan
        await tester.pump();
        expect(picked, 'Kecelakaan');
      },
    );

    testWidgets(
      'SosButton animates cleanly without blocking & triggers SOS callback',
      (tester) async {
        var triggers = 0;
        await tester.pumpWidget(
          _harness(Center(child: SosButton(onTrigger: () => triggers++))),
        );

        expect(find.text('SOS'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.byType(SosButton));
        await tester.pump(const Duration(milliseconds: 50));
        expect(triggers, 1);
      },
    );

    testWidgets(
      'SosTopLeftDock transitions modes, accuracy thresholds, account/settings & collapse',
      (tester) async {
        var isOpen = true;
        var mode = 'sos';
        var accuracy = 15;
        var accuracyTaps = 0;
        var accountTaps = 0;
        var settingsTaps = 0;

        await tester.pumpWidget(
          _harness(
            Align(
              alignment: Alignment.topLeft,
              child: StatefulBuilder(
                builder: (context, setState) => SosTopLeftDock(
                  isSidebarOpen: isOpen,
                  reporterMode: mode,
                  gpsAccuracy: accuracy,
                  displayName: 'Wahib Josh',
                  locationLabel: 'FTUI Depok',
                  onlineCount: 4,
                  onToggleSidebar: () => setState(() => isOpen = !isOpen),
                  onModeChanged: (m) => setState(() => mode = m),
                  onAccuracyTap: () => setState(() {
                    accuracyTaps++;
                    accuracy = accuracy <= 25 ? 42 : 95;
                  }),
                  onAccountTap: () => accountTaps++,
                  onSettingsTap: () => settingsTaps++,
                ),
              ),
            ),
          ),
        );

        expect(find.text('Hai, Wahib Josh!'), findsOneWidget);
        expect(find.text('FTUI Depok'), findsOneWidget);
        expect(find.text('±15m'), findsOneWidget);

        await tester.tap(find.text('±15m'));
        await tester.pump();
        expect(accuracyTaps, 1);
        expect(find.text('±42m'), findsOneWidget);

        await tester.tap(find.text('Laporan'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(mode, 'form');

        await tester.tap(find.textContaining('Warga'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(mode, 'community');

        await tester.tap(find.byTooltip('Akun'));
        await tester.pump();
        await tester.tap(find.byTooltip('Pengaturan'));
        await tester.pump();
        expect(accountTaps, 1);
        expect(settingsTaps, 1);

        // Collapse HUD outerbox via chevron tab
        await tester.tap(find.byIcon(Icons.chevron_left));
        await tester.pump();
        expect(isOpen, isFalse);
        expect(find.text('Hai, Wahib Josh!'), findsNothing);
      },
    );

    testWidgets(
      'SosFormDrawer captures title, narrative, switch to Warga & submit',
      (tester) async {
        final titleCtrl = TextEditingController();
        final bodyCtrl = TextEditingController();
        addTearDown(() {
          titleCtrl.dispose();
          bodyCtrl.dispose();
        });
        var submitted = false;
        var switched = false;

        await tester.pumpWidget(
          _harness(
            SingleChildScrollView(
              child: SosFormDrawer(
                titleController: titleCtrl,
                narrativeController: bodyCtrl,
                selectedCategory: 'Medis',
                onCategoryChanged: (_) {},
                photoPath: null,
                photoData: null,
                onPhotoPicked: (_) {},
                onPhotoRemoved: () {},
                onVoiceReportTap: () {},
                onSubmit: () => submitted = true,
                onSwitchToCommunity: () => switched = true,
              ),
            ),
          ),
        );

        final fields = find.byType(TextField);
        await tester.enterText(fields.first, 'Banjir Gerbang Kukusan');
        await tester.enterText(
          fields.at(1),
          'Air setinggi lutut menghambat akses.',
        );
        await tester.pump();
        expect(titleCtrl.text, 'Banjir Gerbang Kukusan');

        await tester.tap(find.byType(SosDrawerSubmitButton));
        await tester.pump();
        expect(submitted, isTrue);

        await tester.tap(find.text('Warga'));
        await tester.pump();
        expect(switched, isTrue);
      },
    );
  });

  group('INT09 CommunityDirectoryPanel Functional Slices', () {
    final members = [
      const DirectoryMember(
        id: 'u_josh',
        username: 'josh_reporter',
        displayName: 'Wahib Josh',
        role: 'reporter',
        bio: 'Koordinator RW 04',
        phone: '+628117998790',
        instagram: 'wahib.josh',
        isOnline: true,
        latitude: -6.3621,
        longitude: 106.8249,
        distanceM: 0,
      ),
      const DirectoryMember(
        id: 'u_ahmad',
        username: 'ahmad_volunteer',
        displayName: 'Ahmad Relawan',
        role: 'volunteer',
        bio: 'Medis Lapangan UI',
        phone: '+62812****7890',
        instagram: 'ahmad_siaga',
        isOnline: false,
        latitude: -6.3645,
        longitude: 106.8271,
        distanceM: 360.0,
      ),
    ];

    testWidgets(
      'renders skeleton while loading and filters + expands member cards cleanly',
      (tester) async {
        await tester.pumpWidget(
          _harness(const CommunityDirectoryPanel(members: [], isLoading: true)),
        );
        expect(find.byType(DirectorySkeletonList), findsOneWidget);

        DirectoryMember? focused;
        await tester.pumpWidget(
          _harness(
            SizedBox(
              width: 380,
              height: 600,
              child: CommunityDirectoryPanel(
                members: members,
                currentUserId: 'u_josh',
                onFocusMember: (m) => focused = m,
              ),
            ),
          ),
        );

        expect(find.byType(DirectoryMemberCard), findsNWidgets(2));
        expect(find.text('1 aktif / 2'), findsOneWidget);

        // Filter online-only via chip
        await tester.tap(find.byKey(const Key('directory_online_filter_chip')));
        await tester.pump();
        expect(find.byType(DirectoryMemberCard), findsOneWidget);
        expect(find.text('Wahib Josh (Anda)'), findsOneWidget);
        expect(find.text('Ahmad Relawan'), findsNothing);

        // Disable online filter, then search by bio keyword
        await tester.tap(find.byKey(const Key('directory_online_filter_chip')));
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('directory_search_field')),
          'Medis',
        );
        await tester.pump();
        expect(find.byType(DirectoryMemberCard), findsOneWidget);
        expect(find.text('Ahmad Relawan'), findsOneWidget);

        // Expand Ahmad card to view detail & trigger onFocusMember
        await tester.tap(find.byType(DirectoryMemberCard));
        await tester.pump();
        expect(find.byType(DirectoryMemberDetailCard), findsOneWidget);
        await tester.tap(find.byIcon(Icons.center_focus_strong_rounded));
        await tester.pump();
        expect(focused?.id, 'u_ahmad');
      },
    );
  });

  group('INT09 SosFullscreenOverlay + SosSettingsModal End-to-End Slice', () {
    testWidgets(
      'validates fields, saves PATCH /api/auth/me, changes password & deletes account',
      (tester) async {
        final calls = <String>[];
        var isSoundOn = true;
        var signedOut = false;
        var closed = false;

        final api = ApiClient(
          baseUrl: 'http://127.0.0.1:8000',
          client: MockClient((req) async {
            calls.add('${req.method} ${req.url.path}');
            if (req.url.path == '/api/auth/login' && req.method == 'POST') {
              return http.Response(
                jsonEncode({
                  'access_token': 'tok-09-ui',
                  'token_type': 'bearer',
                  'user': {
                    'id': 'u_josh',
                    'username': 'josh_reporter',
                    'display_name': 'Wahib Josh',
                    'role': 'reporter',
                    'verified': true,
                    'phone': '+628117998790',
                    'email': 'wahibjosh@gmail.com',
                    'bio': 'Koordinator Awal',
                    'instagram': 'josh.awal',
                    'avatar_data': null,
                  },
                  'survey': {
                    'profession': 'Dokter',
                    'interest_text': 'Evakuasi awal',
                    'survey_completed': true,
                    'offer_opt_in': true,
                  },
                }),
                200,
              );
            }
            if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(
                jsonEncode({
                  'user': {
                    'id': 'u_josh',
                    'username': 'josh_reporter',
                    'display_name': body['display_name'],
                    'role': 'reporter',
                    'verified': true,
                    'phone': '+628117998790',
                    'email': 'wahibjosh@gmail.com',
                    'bio': body['bio'] ?? '',
                    'instagram': body['instagram'] ?? '',
                    'avatar_data': body['avatar_data'],
                  },
                  'survey': {
                    'profession': body['profession'] ?? 'Dokter',
                    'interest_text': body['interest_text'] ?? '',
                    'survey_completed': true,
                    'offer_opt_in': body['survey_offer_opt_in'] ?? true,
                  },
                }),
                200,
              );
            }
            if (req.url.path == '/api/auth/password/verify-current' &&
                req.method == 'POST') {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              if (body['current_password'] != 'joshwahib') {
                return http.Response(jsonEncode({'detail': 'wrong'}), 401);
              }
              return http.Response(
                jsonEncode({'status': 'current_password_verified', 'reset_token': 'tok-cur-09'}),
                200,
              );
            }
            if (req.url.path == '/api/auth/password/reset' &&
                req.method == 'POST') {
              return http.Response(
                jsonEncode({'status': 'password_reset_complete'}),
                200,
              );
            }
            if (req.url.path == '/api/auth/me' && req.method == 'DELETE') {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              if (body['confirmed'] != true) {
                return http.Response(jsonEncode({'detail': 'need_confirm'}), 400);
              }
              return http.Response(
                jsonEncode({'status': 'account_deleted'}),
                200,
              );
            }
            return http.Response('{"detail":"unexpected"}', 500);
          }),
        );
        addTearDown(api.dispose);

        final auth = AuthSessionService(api: api, inMemoryOnly: true);
        addTearDown(auth.dispose);
        await auth.signIn(
          username: 'wahibjosh@gmail.com',
          password: 'joshwahib',
        );

        // 1) Verify account fullscreen overlay renders Background_Account.jpg & session data
        await tester.pumpWidget(
          _harness(
            Stack(
              children: [
                SosFullscreenOverlay(
                  activeOverlay: 'account',
                  isSoundOn: isSoundOn,
                  onSoundToggled: (_) {},
                  onClose: () {},
                  authSession: auth,
                  api: api,
                ),
              ],
            ),
          ),
        );
        expect(find.text('My Account'), findsOneWidget);
        expect(find.text('Wahib Josh'), findsOneWidget);

        // 2) Verify settings fullscreen overlay + live validation + real save + password + delete
        await tester.pumpWidget(
          _harness(
            StatefulBuilder(
              builder: (context, setState) => Stack(
                children: [
                  SosFullscreenOverlay(
                    activeOverlay: 'settings',
                    isSoundOn: isSoundOn,
                    onSoundToggled: (v) => setState(() => isSoundOn = v),
                    onClose: () => closed = true,
                    onSignOut: () => signedOut = true,
                    authSession: auth,
                    api: api,
                  ),
                ],
              ),
            ),
          ),
        );

        expect(find.text('Edit Profile'), findsOneWidget);
        expect(find.text('Setting'), findsNothing);
        expect(find.byType(SosSettingsModal), findsOneWidget);
        expect(find.byKey(const Key('edit_profile_profession')), findsNothing);
        expect(find.text('Minat / Deskripsi'), findsOneWidget);

        // Validate short Minat / Deskripsi rejection before submitting
        await tester.enterText(
          find.byKey(const Key('edit_profile_interest')),
          'D',
        );
        await tester.ensureVisible(
          find.byKey(const Key('edit_profile_save_btn')),
        );
        await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
        await tester.pump();
        expect(find.textContaining('minimal 4 karakter'), findsOneWidget);

        // Fill valid Display Name + Minat / Deskripsi -> triggers PATCH /api/auth/me preserving Profesi
        await tester.enterText(
          find.byKey(const Key('edit_profile_display_name')),
          'Josh Terverifikasi',
        );
        await tester.enterText(
          find.byKey(const Key('edit_profile_interest')),
          'Menangani pasien penyakit kaki dan cedera sendi',
        );
        await tester.ensureVisible(
          find.byKey(const Key('edit_profile_save_btn')),
        );
        await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
        await tester.pumpAndSettle();

        expect(auth.currentSession?.displayName, 'Josh Terverifikasi');
        expect(auth.currentSession?.profession, 'Dokter');
        expect(
          auth.currentSession?.interestText,
          'Menangani pasien penyakit kaki dan cedera sendi',
        );

        // Open blurred Delete Account confirmation dialog: cancel via No, then confirm via Yes -> calls DELETE /api/auth/me {confirmed: true}
        await tester.ensureVisible(
          find.byKey(const Key('danger_toggle_delete')),
        );
        await tester.tap(find.byKey(const Key('danger_toggle_delete')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Benarkah anda ingin melakukan'), findsOneWidget);
        await tester.tap(find.byKey(const Key('delete_confirm_no')));
        await tester.pumpAndSettle();
        expect(auth.isAuthenticated, isTrue);

        // Open Change Password Form 1 -> reject wrong current password -> verify current -> Form 2 -> Done -> slide to Sign in -> re-login
        await tester.ensureVisible(
          find.byKey(const Key('danger_toggle_password')),
        );
        await tester.tap(find.byKey(const Key('danger_toggle_password')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('verify_current_pwd_input')),
          'wrong-old',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('verify_current_pwd_submit')));
        await tester.pumpAndSettle();
        expect(find.text('Kata sandi saat ini salah.'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('verify_current_pwd_input')),
          'joshwahib',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('verify_current_pwd_submit')));
        await tester.pumpAndSettle();
        expect(find.text('Change Password'), findsOneWidget);
        expect(find.text('Choose your own'), findsNothing);
        await tester.enterText(find.byType(TextField).at(0), 'NewStrong#26');
        await tester.enterText(find.byType(TextField).at(1), 'Mismatch#26');
        await tester.pump();
        expect(find.text('Done'), findsOneWidget);

        await tester.enterText(find.byType(TextField).at(1), 'NewStrong#26');
        await tester.pump();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.text('Password has been changed'), findsOneWidget);

        // Re-login with new password pops back to SosSettingsModal cleanly
        await tester.enterText(find.byType(TextField).at(1), 'NewStrong#26');
        await tester.pump();
        await tester.tap(find.text('Sign in').last);
        await tester.pumpAndSettle();
        expect(find.byType(SosSettingsModal), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('danger_toggle_delete')),
        );
        await tester.tap(find.byKey(const Key('danger_toggle_delete')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('delete_confirm_yes')));
        await tester.pumpAndSettle();

        expect(signedOut, isTrue);
        expect(closed, isTrue);
        expect(auth.isAuthenticated, isFalse);
        expect(
          calls,
          containsAll([
            'PATCH /api/auth/me',
            'POST /api/auth/password/verify-current',
            'POST /api/auth/password/reset',
            'DELETE /api/auth/me',
          ]),
        );
      },
    );

    test(
      'All required Bagian 09 Commensys Logo, Background & Category assets exist with valid binary headers',
      () {
        const pngAssets = [
          'assets/images/Logo_Gambar_crop.png',
          'assets/images/Logo_Title_crop.png',
          'assets/images/Logo_2A_crop.png',
          'assets/images/Logo_2B_crop.png',
          'assets/images/Logo_Checklist_crop.png',
          'assets/images/Komponen_Medis_crop.png',
          'assets/images/Komponen_Kebakaran_crop.png',
          'assets/images/Komponen_Security_crop.png',
          'assets/images/Komponen_Kecelakaan_crop.png',
        ];
        for (final path in pngAssets) {
          final f = File(path);
          expect(f.existsSync(), isTrue, reason: '$path missing');
          final bytes = f.readAsBytesSync();
          expect(bytes.take(4).toList(), [
            0x89,
            0x50,
            0x4E,
            0x47,
          ], reason: '$path not PNG');
        }

        const jpgAssets = [
          'assets/images/Background_Setting.jpg',
          'assets/images/Background_Account.jpg',
        ];
        for (final path in jpgAssets) {
          final f = File(path);
          expect(f.existsSync(), isTrue, reason: '$path missing');
          final bytes = f.readAsBytesSync();
          expect(bytes.take(3).toList(), [
            0xFF,
            0xD8,
            0xFF,
          ], reason: '$path not JPEG');
        }
      },
    );
  });
}
