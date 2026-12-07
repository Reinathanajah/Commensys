import 'package:commencys/screens/settings_screen.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/account/account_dialog.dart';
import 'package:commencys/widgets/account/report_account_dialog.dart';
import 'package:commencys/widgets/profile/crop/profile_photo_crop_dialog.dart';
import 'package:commencys/widgets/sos/overlays/sos_fullscreen_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';
import 'device_family_matrix.dart';

void main() {
  testWidgets('Settings, Profile overlay, Crop dialog, and Account modals fit all 5 device families + 1.4x zoom', (tester) async {
    final (api, auth) = await buildResponsiveAuthFixture(role: 'admin');
    final audit = ResponsiveAuditCollector();
    addTearDown(() { auth.dispose(); api.dispose(); resetDeviceProfile(tester); });
    final profiles = [...kFourPlusDeviceFamilies, kZoomedCompactPhone];

    for (final profile in profiles) {
      await configureDeviceProfile(tester, profile);

      await tester.pumpWidget(wrapWithProfile(
        profile,
        SettingsScreen(key: ValueKey('settings_${profile.name}'), location: ResponsiveStubLocation(), authSession: auth, api: api),
      ));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'Settings@${profile.name}');
      expect(find.byKey(const Key('settings_edit_profile_btn')), findsNothing);
      expect(find.byKey(const Key('settings_report_account_btn')), findsNothing);
      audit.checkInsideViewportWidth(tester, find.byKey(const Key('settings_avatar_edit_btn')), profile, 'Settings@${profile.name}', label: 'Edit Foto Profil');
      audit.checkTapTargetAtLeast44(tester, find.byKey(const Key('settings_avatar_edit_btn')), 'Settings@${profile.name}', label: 'Edit Foto Profil');

      await tester.pumpWidget(wrapWithProfile(
        profile,
        Scaffold(
          backgroundColor: AppTokens.navyCanvasTop,
          body: SosFullscreenOverlay(
            key: ValueKey('overlay_set_${profile.name}'),
            activeOverlay: 'settings',
            fillPositioned: false,
            isSoundOn: true,
            onSoundToggled: (_) {},
            onClose: () {},
            authSession: auth,
            api: api,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'OverlaySettings@${profile.name}');
      final delBtn = find.byKey(const Key('danger_toggle_delete'));
      if (delBtn.evaluate().isNotEmpty) {
        await tester.ensureVisible(delBtn.first);
        await tester.tap(delBtn.first);
        await tester.pumpAndSettle();
        audit.recordFlutterErrors(tester, 'OverlaySettings(DeleteBlurDialog)@${profile.name}');
        final noBtn = find.byKey(const Key('delete_confirm_no'));
        if (noBtn.evaluate().isNotEmpty) {
          await tester.tap(noBtn.first);
          await tester.pumpAndSettle();
        }
      }
      final repCard = find.text('Report Account');
      if (repCard.evaluate().isNotEmpty) {
        await tester.ensureVisible(repCard.first);
        await tester.tap(repCard.first);
        await tester.pumpAndSettle();
        audit.recordFlutterErrors(tester, 'OverlaySettings(ReportAccountPopup)@${profile.name}');
        final cancelBtn = find.text('Batal');
        if (cancelBtn.evaluate().isNotEmpty) {
          await tester.tap(cancelBtn.first);
          await tester.pumpAndSettle();
        }
      }

      await tester.pumpWidget(wrapWithProfile(
        profile,
        Scaffold(
          backgroundColor: AppTokens.navyCanvasTop,
          body: SosFullscreenOverlay(
            key: ValueKey('overlay_acc_${profile.name}'),
            activeOverlay: 'account',
            fillPositioned: false,
            isSoundOn: true,
            onSoundToggled: (_) {},
            onClose: () {},
            onSwitchToSettings: () {},
            authSession: auth,
            api: api,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'OverlayAccount@${profile.name}');
      final personalInfo = find.text('Personal Info');
      if (personalInfo.evaluate().isNotEmpty) {
        await tester.ensureVisible(personalInfo.first);
        await tester.tap(personalInfo.first);
        await tester.pumpAndSettle();
        audit.recordFlutterErrors(tester, 'OverlayAccount(PersonalInfo)@${profile.name}');
      }

      await tester.pumpWidget(wrapWithProfile(
        profile,
        Scaffold(
          backgroundColor: AppTokens.navyCanvasTop,
          body: ProfilePhotoCropDialog(key: ValueKey('crop_${profile.name}'), imageBytes: samplePngBytes()),
        ),
      ));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'CropDialog@${profile.name}');
      audit.checkInsideViewportWidth(tester, find.byKey(const Key('avatar_crop_apply_btn')), profile, 'CropDialog@${profile.name}', label: 'Crop Gunakan');

      await tester.pumpWidget(wrapWithProfile(
        profile,
        Scaffold(body: ReportAccountDialog(key: ValueKey('repdlg_${profile.name}'), apiClient: api, authorizationHeader: 'Bearer tok-resp')),
      ));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'ReportDialog@${profile.name}');

      await tester.pumpWidget(wrapWithProfile(
        profile,
        Scaffold(body: AccountDialog(key: ValueKey('accdlg_${profile.name}'), onClose: () {}, authSession: auth, apiClient: api)),
      ));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'AccountDialog@${profile.name}');

      audit.checkCondition(
        find.text('Laporkan Akun Mencurigakan').evaluate().isEmpty,
        '[AccountDialog@${profile.name}] should exclude reporting button',
      );
    }

    expect(audit.failures, isEmpty, reason: audit.failures.join('\n'));
  });
}
