import 'dart:io';

import 'package:commencys/models/directory_member.dart';
import 'package:commencys/services/profile_validation.dart';
import 'package:commencys/widgets/category_selector.dart';
import 'package:commencys/widgets/sos/community_directory_panel.dart';
import 'package:commencys/widgets/sos/sos_form_drawer.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';
import 'package:commencys/widgets/sos/sos_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('INT09 Profile Validation Helpers', () {
    test('validateWhatsAppInput accepts empty and valid digits, rejects invalid', () {
      expect(validateWhatsAppInput('').valid, isTrue);
      final ok = validateWhatsAppInput('+62 812-3456-7890');
      expect(ok.valid, isTrue);
      expect(ok.normalized, '+6281234567890');

      expect(validateWhatsAppInput('abc123456').valid, isFalse);
      expect(validateWhatsAppInput('12345').valid, isFalse);
    });

    test('validateInstagramInput normalizes @/URL handle and rejects invalid', () {
      expect(validateInstagramInput('').valid, isTrue);
      final ok = validateInstagramInput('@Budi_Santoso.26');
      expect(ok.valid, isTrue);
      expect(ok.normalized, 'Budi_Santoso.26');

      final fromUrl = validateInstagramInput('https://instagram.com/warga_siaga/');
      expect(fromUrl.valid, isTrue);
      expect(fromUrl.normalized, 'warga_siaga');

      expect(validateInstagramInput('bad handle!').valid, isFalse);
    });
  });

  group('INT09 Light Civic Controls & Forms', () {
    testWidgets('QuickCategorySelector keeps 4 craters & selects expected category',
        (tester) async {
      String? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: QuickCategorySelector(
                selectedCategory: null,
                onCategoryChanged: (val) => picked = val,
              ),
            ),
          ),
        ),
      );

      expect(find.byType(InkWell), findsNWidgets(4));
      await tester.tap(find.byType(InkWell).at(1));
      await tester.pump();
      expect(picked, 'Kebakaran');
    });

    testWidgets('SosButton displays crisp SOS label and invokes trigger',
        (tester) async {
      var triggered = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SosButton(onTrigger: () => triggered = true),
            ),
          ),
        ),
      );

      expect(find.text('SOS'), findsOneWidget);
      await tester.tap(find.byType(SosButton));
      await tester.pump();
      expect(triggered, isTrue);
    });

    testWidgets('SosFormDrawer switches to Komunitas Siaga cleanly',
        (tester) async {
      var switched = false;
      final titleCtrl = TextEditingController();
      final bodyCtrl = TextEditingController();
      addTearDown(() {
        titleCtrl.dispose();
        bodyCtrl.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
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
                onSubmit: () {},
                onSwitchToCommunity: () => switched = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Formulir Laporan Kejadian'), findsOneWidget);
      expect(find.text('Warga'), findsOneWidget);
      await tester.tap(find.text('Warga'));
      await tester.pump();
      expect(switched, isTrue);
    });
  });

  group('INT09 CommunityDirectoryPanel & SosSettingsModal', () {
    testWidgets('CommunityDirectoryPanel filters search, expands detail & focuses member',
        (tester) async {
      DirectoryMember? focused;
      final members = [
        const DirectoryMember(
          id: 'u-1',
          username: 'budi_relawan',
          displayName: 'Budi Relawan',
          role: 'volunteer',
          isOnline: true,
          bio: 'Tim evakuasi lantai 2',
          phone: '08123456789',
          instagram: 'budi.ui',
          latitude: -6.3612,
          longitude: 106.8271,
        ),
        const DirectoryMember(
          id: 'u-2',
          username: 'sari_warga',
          displayName: 'Sari Warga',
          role: 'citizen',
          isOnline: false,
          bio: 'Penghuni Asrama A',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommunityDirectoryPanel(
              members: members,
              onFocusMember: (m) => focused = m,
            ),
          ),
        ),
      );

      expect(find.text('Komunitas Siaga'), findsOneWidget);
      expect(find.text('1 aktif / 2'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('directory_search_field')),
        'Budi',
      );
      await tester.pump();
      expect(find.text('Budi Relawan'), findsOneWidget);
      expect(find.text('Sari Warga'), findsNothing);

      await tester.tap(find.text('Budi Relawan'));
      await tester.pump();
      expect(focused?.id, 'u-1');
      expect(find.text('WA: 08123456789'), findsOneWidget);
      expect(find.text('IG: @budi.ui'), findsOneWidget);
    });

    testWidgets('SosSettingsModal uses Edit Profile header, hides Profesi/Ubah Foto, renames Minat / Deskripsi & keeps toggles',
        (tester) async {
      bool soundOn = true;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0E295E),
            body: SingleChildScrollView(
              child: SosSettingsModal(
                isSoundOn: soundOn,
                onSoundToggled: (v) => soundOn = v,
                onBack: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Edit Profile'), findsOneWidget);
      expect(find.text('Setting'), findsNothing);
      expect(find.text('Edit Profile Setting'), findsNothing);
      expect(find.text('Ubah Foto'), findsNothing);
      expect(find.text('ID +62 Wajib'), findsNothing);
      expect(find.text('Profesi'), findsNothing);
      expect(find.byKey(const Key('edit_profile_profession')), findsNothing);
      expect(find.text('Minat / Deskripsi'), findsOneWidget);
      expect(find.text('Profile Description'), findsNothing);
      expect(find.text('WhatsApp Number'), findsNothing);
      expect(find.text('Social Media'), findsOneWidget);
      expect(find.text('LinkedIn'), findsOneWidget);
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('Facebook'), findsOneWidget);
      expect(find.text('Danger Zone'), findsNothing);
      expect(find.text('Change Password'), findsOneWidget);
      expect(find.text('Delete Account'), findsOneWidget);
      expect(find.text('Home Widget'), findsNothing);
      expect(find.text('Sound'), findsNothing);
      expect(find.text('Back'), findsNothing);
      expect(find.text('Notification'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
      expect(tester.widget<Icon>(find.byIcon(Icons.notifications_rounded)).color, const Color(0xFF1D4ED8));
      expect(tester.widget<Icon>(find.byIcon(Icons.flag_rounded)).color, const Color(0xFF1D4ED8));
      final notifSwitch = tester.widget<Switch>(find.byKey(const Key('toggle_app_notification')));
      expect(notifSwitch.value, isTrue);
      expect(notifSwitch.activeThumbColor, const Color(0xFF0A1938));
      expect(notifSwitch.activeTrackColor, const Color(0xFFBFDBFE));

      expect(find.byKey(const Key('edit_profile_phone')), findsNothing);
      await tester.enterText(
        find.byKey(const Key('edit_profile_interest')),
        'Siaga Fakultas',
      );
      await tester.pump();
      expect(find.text('14/400'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('edit_profile_save_btn')));
      await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
      await tester.pump();
      expect(
        find.text('Profil tervalidasi (mode pratinjau tanpa sesi aktif).'),
        findsOneWidget,
      );

      await tester.ensureVisible(find.byKey(const Key('danger_toggle_delete')));
      await tester.tap(find.byKey(const Key('danger_toggle_delete')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Benarkah anda ingin melakukan'), findsOneWidget);
      expect(find.byKey(const Key('delete_confirm_yes')), findsOneWidget);
      expect(find.byKey(const Key('delete_confirm_no')), findsOneWidget);
      await tester.tap(find.byKey(const Key('delete_confirm_no')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('danger_toggle_password')));
      await tester.tap(find.byKey(const Key('danger_toggle_password')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('verify_current_pwd_submit')), findsOneWidget);
      expect(find.byKey(const Key('verify_current_forgot_pwd_btn')), findsOneWidget);
    });

    testWidgets('CommunityDirectoryPanel supports online-only chip and distance badge',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CommunityDirectoryPanel(
              members: [
                DirectoryMember(
                  id: 'u1',
                  username: 'budi',
                  displayName: 'Budi Siaga',
                  role: 'reporter',
                  isOnline: true,
                  distanceM: 185.0,
                ),
                DirectoryMember(
                  id: 'u2',
                  username: 'citra',
                  displayName: 'Citra Offline',
                  role: 'reporter',
                  isOnline: false,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Citra Offline'), findsOneWidget);
      await tester.tap(find.byKey(const Key('directory_online_filter_chip')));
      await tester.pump();
      expect(find.text('Citra Offline'), findsNothing);
      expect(find.text('Budi Siaga'), findsOneWidget);

      await tester.tap(find.text('Budi Siaga'));
      await tester.pump();
      expect(find.text('185 m'), findsOneWidget);
    });

    test('All Bagian 09 Flutter modules obey <= 350 LOC cohesion ceiling', () {
      final files = <File>[
        File('lib/models/directory_member.dart'),
        File('lib/widgets/category_selector.dart'),
        File('lib/widgets/sos/sos_top_left_dock.dart'),
        File('lib/widgets/sos/community_directory_panel.dart'),
        File('lib/widgets/sos/sos_settings_modal.dart'),
        ...Directory('lib/widgets/hud').listSync().whereType<File>(),
        ...Directory('lib/widgets/directory').listSync().whereType<File>(),
        ...Directory('lib/widgets/profile').listSync().whereType<File>(),
      ];
      for (final file in files) {
        final loc = file.readAsLinesSync().length;
        expect(loc, lessThanOrEqualTo(350), reason: '${file.path} has $loc LOC');
      }
    });
  });
}
