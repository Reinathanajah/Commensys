import 'dart:convert';

import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/widgets/sos/sos_drawer_fields.dart';
import 'package:commencys/widgets/sos/sos_form_drawer.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

void main() {
  testWidgets(
    'SosFormDrawer photo retake, voice status badge, category switch & submit',
    (tester) async {
      var captureIndex = 0;
      final media = MediaCaptureService(
        picker: (_) async {
          captureIndex += 1;
          return XFile.fromData(
            samplePngBytes(),
            name: 'shot_$captureIndex.png',
            path: '/tmp/shot_$captureIndex.png',
          );
        },
      );

      CapturedPhoto? photo;
      String selectedCategory = 'Medis';
      var submitted = false;
      var voiceTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (ctx, setState) => Scaffold(
              body: SingleChildScrollView(
                child: SosFormDrawer(
                  titleController: TextEditingController(
                    text: 'Api di Lantai 2',
                  ),
                  narrativeController: TextEditingController(
                    text: 'Asap tebal keluar dari panel',
                  ),
                  selectedCategory: selectedCategory,
                  photoPath: photo?.path,
                  photoData: photo?.base64Data,
                  attachedVoiceDuration: '00:09',
                  mediaService: media,
                  onCategoryChanged: (cat) =>
                      setState(() => selectedCategory = cat),
                  onPhotoPicked: (_) {},
                  onCapturedPhoto: (p) => setState(() => photo = p),
                  onPhotoRemoved: () => setState(() => photo = null),
                  onVoiceReportTap: () => voiceTapped = true,
                  onSubmit: () => submitted = true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('00:09'), findsOneWidget);
      await tester.tap(find.text('Kebakaran'));
      await tester.pump();
      expect(selectedCategory, 'Kebakaran');

      await tester.tap(find.text('Kamera'));
      await tester.pumpAndSettle();
      expect(find.text('Pilih Sumber Foto Kejadian'), findsNothing);
      expect(find.text('Pilih Gambar'), findsNothing);
      expect(find.byKey(const Key('photo_source_gallery_btn')), findsNothing);
      expect(find.text('Buka kamera perangkat secara langsung'), findsNothing);
      expect(find.text('Unggah foto kejadian dari penyimpanan'), findsNothing);
      expect(find.byKey(const Key('photo_source_close_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('photo_source_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Sesuaikan Foto'), findsNothing);
      expect(photo?.path, '/tmp/shot_1.png');

      await tester.tap(find.text('Ambil Ulang'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('photo_source_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Sesuaikan Foto'), findsNothing);
      expect(photo?.path, '/tmp/shot_2.png');

      await tester.tap(find.byIcon(Icons.mic_rounded).first);
      expect(voiceTapped, isTrue);

      final submitFinder = find.byType(SosDrawerSubmitButton);
      await tester.ensureVisible(submitFinder);
      await tester.tap(submitFinder);
      expect(submitted, isTrue);
    },
  );

  testWidgets(
    'SosScreen Inform an Event preloads live location, captures photo, submits with auth & coherence',
    (tester) async {
      final state = <String, dynamic>{};
      final api = buildStatefulFakeApi(state);
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
      final loc = FakeLocationService();
      final liveLoc = LiveLocationController(
        locationService: loc,
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      await liveLoc.setManualPoint(const LatLng(-6.3688, 106.8299));
      final coh = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: liveLoc,
      );
      final media = MediaCaptureService(
        picker: (_) async => XFile.fromData(
          samplePngBytes(),
          name: 'rep.png',
          path: '/tmp/rep.png',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SosScreen(
            api: api,
            authSession: auth,
            liveLocation: liveLoc,
            coherence: coh,
            mediaService: media,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byKey(const Key('home_inform_event_box')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.byKey(const Key('inform_cat_Fasilitas')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.enterText(
        find.byKey(const Key('inform_event_title_input')),
        'Kabel Listrik Terputus',
      );
      await tester.enterText(
        find.byKey(const Key('inform_event_desc_input')),
        'Membahayakan pejalan kaki depan aula',
      );

      await tester.tap(find.byKey(const Key('inform_photo_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('photo_source_close_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('photo_source_camera_btn')), findsNothing);

      await tester.tap(find.byKey(const Key('inform_photo_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Pilih Gambar'), findsNothing);
      await tester.tap(find.byKey(const Key('photo_source_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Sesuaikan Foto'), findsNothing);
      expect(find.byKey(const Key('inform_photo_preview_box')), findsOneWidget);

      await tester.tap(find.byKey(const Key('incident_photo_thumb_tap_0')));
      await tester.pumpAndSettle();
      expect(find.text('Sesuaikan Foto'), findsNothing);
      expect(find.byKey(const Key('evidence_photo_close_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('evidence_photo_close_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('inform_photo_preview_box')), findsOneWidget);

      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const Key('inform_event_primary_btn')), findsNothing);
      expect(coh.recentIncidents.length, 1);
      final payload = state['lastPayload'] as Map<String, dynamic>;
      expect(payload['latitude'], -6.3688);
      expect(payload['longitude'], 106.8299);
      expect(payload['reporter_name'], 'Wahib Josh');
      final decodedPhoto = base64Decode(payload['photo_data'] as String);
      expect(MediaCaptureService.detectImageMimeType(decodedPhoto), 'image/png');
      expect(state['authHeaders'].last, 'Bearer jwt.wahib');

      coh.dispose();
      liveLoc.dispose();
      auth.dispose();
      api.dispose();
    },
  );
}
