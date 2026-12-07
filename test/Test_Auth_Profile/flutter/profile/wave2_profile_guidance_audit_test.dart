import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:commencys/services/media/avatar_crop_processor.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/account/report_account_dialog.dart';
import 'package:commencys/widgets/profile/civic_profile_input_decoration.dart';
import 'package:commencys/widgets/profile/profile_avatar_editor.dart';
import 'package:commencys/widgets/profile/sections/profile_danger_zone.dart';
import 'package:commencys/widgets/profile/sections/profile_report_form.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const String _pngBase64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  test('decodeBase64AvatarUri caches identical buffer identity for identical data URIs', () {
    const uri = 'data:image/png;base64,$_pngBase64';
    final first = decodeBase64AvatarUri(uri);
    final second = decodeBase64AvatarUri(uri);
    expect(first, isNotNull);
    expect(identical(first, second), isTrue);
  });

  test('civicProfileInputDecoration enforces accessible 3:1 controlBorder', () {
    final deco = civicProfileInputDecoration('Nama tampilan');
    expect((deco.enabledBorder! as OutlineInputBorder).borderSide.color, AppTokens.controlBorder);
    expect((deco.border! as OutlineInputBorder).borderSide.color, AppTokens.controlBorder);
  });

  testWidgets('Avatar editor pills meet >= 44px touch target & expose semantic labels', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProfileAvatarEditor(
          avatarData: 'data:image/png;base64,${base64Encode(base64Decode(_pngBase64))}',
          username: 'reka',
          onPickAvatar: () {},
          onClearAvatar: () {},
        ),
      ),
    ));
    expect(find.text('Ubah Foto'), findsNothing);
    expect(find.text('Edit @reka Profile'), findsNothing);
    final clearBadge = find.byKey(const Key('edit_profile_clear_avatar_btn'));
    expect(tester.getRect(clearBadge).height, greaterThanOrEqualTo(44.0));
    final clearPill = find.ancestor(of: find.text('Hapus'), matching: find.byType(InkWell));
    expect(tester.getRect(clearPill).height, greaterThanOrEqualTo(44.0));
    expect(tester.getSemantics(clearBadge).label, contains('Hapus foto profil'));
  });

  testWidgets('SosSettingsModal updates scoped fields without redundant avatar churn & syncs accordion/switch semantics', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SosSettingsModal(
            isSoundOn: false,
            onSoundToggled: (_) {},
            onBack: () {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final semanticsHandle = tester.ensureSemantics();
    try {
      await tester.enterText(
        find.byKey(const Key('edit_profile_interest')),
        'Evakuasi banjir, pohon tumbang, atau utilitas rusak',
      );
      await tester.pump();
      expect(find.text('51/400'), findsOneWidget);
      final chipBox = tester.widget<Container>(
        find.ancestor(of: find.text('Fasilitas & Utilitas'), matching: find.byType(Container)).first,
      );
      final chipDec = chipBox.decoration! as BoxDecoration;
      expect(chipDec.color, Colors.white);
      expect(chipDec.border, isNull);
      expect(chipDec.boxShadow, isNotEmpty);
      expect(tester.widget<Text>(find.text('Fasilitas & Utilitas')).style?.color, AppTokens.royalBlueAccent);
      expect(tester.widget<Text>(find.text('Fasilitas & Utilitas')).style?.fontFamily, 'Plus Jakarta Sans');

      await tester.ensureVisible(find.byKey(const Key('danger_toggle_password')));
      expect(find.text('Danger Zone'), findsNothing);
      expect(tester.getRect(find.byKey(const Key('danger_toggle_password'))).height, greaterThanOrEqualTo(44));
      expect(tester.getRect(find.byKey(const Key('danger_toggle_delete'))).height, greaterThanOrEqualTo(44));
      expect(find.descendant(of: find.byType(ProfileDangerZone), matching: find.byType(Icon)), findsNothing);

      await tester.ensureVisible(find.byKey(const Key('toggle_app_notification')));
      final notifSemantics = tester.getSemantics(find.byKey(const Key('toggle_app_notification')));
      expect(notifSemantics.flagsCollection.isToggled, Tristate.isFalse);
      expect(find.text('Home Widget'), findsNothing);
      expect(find.text('Back'), findsNothing);

      final reportTrigger = find.byKey(const Key('edit_profile_report_account_trigger'));
      await tester.ensureVisible(reportTrigger);
      await tester.tap(reportTrigger);
      await tester.pumpAndSettle();

      final reportField = tester.widget<TextField>(find.descendant(of: find.byType(ProfileReportFormPanel), matching: find.byKey(const Key('report_username_input'))));
      expect((reportField.decoration!.enabledBorder! as OutlineInputBorder).borderSide.color, const Color(0xFF64748B));
      expect(reportField.decoration!.hintText, 'Username');
      expect(find.byKey(const Key('report_reason_counter')), findsOneWidget);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
    } finally {
      semanticsHandle.dispose();
    }
  });

  testWidgets('ReportAccountDialog exposes high-contrast borders & liveRegion error feedback', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ReportAccountDialog())));
    await tester.pumpAndSettle();
    final tf = tester.widget<TextField>(find.byKey(const Key('report_username_input')));
    expect((tf.decoration!.enabledBorder! as OutlineInputBorder).borderSide.color, const Color(0xFF64748B));
    await tester.tap(find.byKey(const Key('report_submit_btn')));
    await tester.pump();
    expect(tester.getSemantics(find.text('Pilih username yang tersedia dari daftar.')).flagsCollection.isLiveRegion, isTrue);
  });
}
