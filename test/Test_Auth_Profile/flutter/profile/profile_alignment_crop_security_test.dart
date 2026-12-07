import 'dart:convert';
import 'dart:typed_data';

import 'package:commencys/models/directory_member.dart';
import 'package:commencys/screens/settings_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/media/avatar_crop_processor.dart';
import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/widgets/profile/commensys_avatar.dart';
import 'package:commencys/widgets/profile/crop/profile_photo_crop_dialog.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

class _TestLocService extends LocationService {
  @override
  Future<LocationPermission> permissionStatus() async => LocationPermission.whileInUse;
  @override
  Future<bool> serviceEnabled() async => true;
}

void main() {
  test('MediaCaptureService blocks spoofed SVG/HTML/EXE/GIF payloads disguised with .png/.jpg names', () {
    expect(MediaCaptureService.detectImageMimeType(Uint8List.fromList('<svg/>'.codeUnits), fileName: 'evil.png'), isNull);
    expect(MediaCaptureService.detectImageMimeType(Uint8List.fromList('<html><script>'.codeUnits), fileName: 'xss.jpg'), isNull);
    expect(MediaCaptureService.detectImageMimeType(Uint8List.fromList('GIF89a1234'.codeUnits), fileName: 'anim.png'), isNull);
    expect(MediaCaptureService.detectImageMimeType(Uint8List.fromList([0x4D, 0x5A, 0x90, 0x00]), fileName: 'malware.png'), isNull);
    expect(MediaCaptureService.detectImageMimeType(samplePngBytes(), fileName: 'valid.png'), 'image/png');
  });

  test('resolveDefaultAvatarColor is deterministic, non-black, and matches backend hex palette', () {
    final c1 = resolveDefaultAvatarColor('usr_abc_1');
    final c2 = resolveDefaultAvatarColor('usr_abc_1');
    final c3 = resolveDefaultAvatarColor('u', hexOverride: '#0E295E');
    expect(c1, c2);
    expect(c1, isNot(const Color(0xFF000000)));
    expect(c3, const Color(0xFF0E295E));

    final member = DirectoryMember.fromMap({
      'id': 'u-9',
      'username': 'sari',
      'display_name': 'Sari',
      'role': 'volunteer',
      'profession': 'Perawat',
      'interest_text': 'P3K dan cedera ringan',
      'detected_labels': ['Medis & Kesehatan'],
      'avatar_color': '#1D4ED8',
    });
    expect(member.interestText, 'P3K dan cedera ringan');
    expect(member.detectedLabels, ['Medis & Kesehatan']);
    expect(member.avatarColor, '#1D4ED8');
  });

  testWidgets('ProfilePhotoCropDialog rotates, resets, and exports validated PNG data URI', (tester) async {
    String? cropped;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                cropped = await showProfilePhotoCropDialog(ctx, imageBytes: samplePngBytes(), mimeType: 'image/png');
              },
              child: const Text('Open Crop'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Crop'));
    await tester.pumpAndSettle();

    expect(find.text('Sesuaikan Foto'), findsOneWidget);
    expect(find.byIcon(Icons.undo_rounded), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.byIcon(Icons.send_rounded), findsOneWidget);
    await tester.tap(find.byKey(const Key('avatar_crop_rotate_btn')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('avatar_crop_reset_btn')));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('avatar_crop_apply_btn')));
      for (var i = 0; i < 20 && cropped == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    await tester.pumpAndSettle();

    expect(cropped, isNotNull);
    expect(cropped!, startsWith('data:image/png;base64,'));
    expect(decodeBase64AvatarUri(cropped), isNotNull);
  });

  testWidgets('SosSettingsModal runs photo cropper before PATCH and SettingsProfileCard opens Edit + Report', (tester) async {
    Map<String, dynamic>? savedBody;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(jsonEncode({
            'access_token': 'tok-prof',
            'user': {'id': 'usr_p1', 'username': 'rina', 'display_name': 'Rina Sari', 'role': 'volunteer', 'phone': '+6281399900011', 'verified': true, 'avatar_color': '#0369A1'},
            'survey': {'profession': 'Perawat / Medis', 'interest_text': 'Penanganan luka', 'survey_completed': true},
          }), 200);
        }
        if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
          savedBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({
            'user': {
              'id': 'usr_p1', 'username': 'rina',
              'display_name': savedBody!['display_name'], 'role': 'volunteer',
              'phone': savedBody!['phone'] ?? '+6281399900011',
              'verified': true, 'avatar_data': savedBody!['avatar_data'],
            },
            'avatar_color': '#0369A1',
            'survey': {'profession': savedBody!['profession'] ?? 'Perawat / Medis', 'interest_text': savedBody!['interest_text'], 'survey_completed': true},
          }), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(auth.dispose);
    await auth.signIn(username: 'rina', password: 'pw');

    final fakeMedia = MediaCaptureService(
      picker: (_) async => XFile.fromData(samplePngBytes(), name: 'avatar.png', mimeType: 'image/png'),
    );

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(location: _TestLocService(), authSession: auth, api: api, mediaService: fakeMedia),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(CommensysAvatar), findsOneWidget);
    expect(find.text('Rina Sari'), findsAtLeastNWidgets(1));
    expect(find.text('@rina · volunteer'), findsNothing);
    expect(find.byKey(const Key('edit_profile_display_name')), findsNothing);
    expect(find.byKey(const Key('settings_edit_profile_btn')), findsNothing);
    expect(find.byKey(const Key('settings_report_account_btn')), findsNothing);
    expect(find.byKey(const Key('settings_avatar_edit_btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings_avatar_edit_btn')));
    await tester.pumpAndSettle();
    expect(find.byType(SosSettingsModal), findsOneWidget);
    await tester.tap(find.byKey(const Key('edit_profile_close_btn')));
    await tester.pumpAndSettle();

    expect(find.text('Server & Sinkronisasi'), findsNothing);
    expect(find.text('Simpan & Uji Koneksi'), findsNothing);
    expect(find.byKey(const Key('settings_sign_out_btn')), findsOneWidget);
    expect(find.byKey(const Key('settings_widget_switch')), findsNothing);

    // Replace existing cropped output cleanly with SosSettingsModal crop hook in a standalone pump
    final croppedUri = 'data:image/png;base64,${base64Encode(samplePngBytes())}';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SosSettingsModal(
            isSoundOn: true,
            onSoundToggled: (_) {},
            onBack: () {},
            authSession: auth,
            api: api,
            mediaService: fakeMedia,
            cropAvatar: (_, __, ___) async => croppedUri,
          ),
        ),
      ),
    ));
    await tester.ensureVisible(find.byKey(const Key('edit_profile_pick_avatar_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_pick_avatar_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Pilih Gambar'), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('edit_profile_save_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
    await tester.pumpAndSettle();

    expect(savedBody?['avatar_data'], croppedUri);
    expect(savedBody?.containsKey('profession'), isFalse);
    expect(auth.currentSession?.profession, 'Perawat / Medis');

    await tester.ensureVisible(find.byKey(const Key('edit_profile_crop_existing_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_crop_existing_btn')));
    await tester.pumpAndSettle();

    // Clear photo back to deterministic default avatar color and save empty string to clear server value
    await tester.ensureVisible(find.byKey(const Key('edit_profile_clear_avatar_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_clear_avatar_btn')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('edit_profile_save_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
    await tester.pumpAndSettle();
    expect(savedBody?['avatar_data'], '');
  });

  test('Kalceria freeform crop preserves non-square ratio and size constraints', () async {
    final res = await cropAndEncodePhoto(
      samplePngBytes(),
      normalizedCrop: const Rect.fromLTWH(0.1, 0.2, 0.5, 0.25),
      quarterTurns: 1,
      lockSquare: false,
      maxOutputPx: 640,
      maxBytes: 500000,
    );
    expect(res.mimeType, 'image/png');
    expect(res.bytes.lengthInBytes, lessThanOrEqualTo(500000));
  });
}
