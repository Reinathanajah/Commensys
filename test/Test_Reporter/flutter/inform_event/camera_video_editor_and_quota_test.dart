import 'dart:convert';
import 'dart:typed_data';

import 'dart:ui' as ui;

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/media/crop_image_encoder.dart';
import 'package:commencys/services/media/media_mime_detector.dart';
import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/services/media/web_camera/web_camera_dialog_frame.dart';
import 'package:commencys/widgets/camera/incident_media_accumulator.dart';
import 'package:commencys/widgets/camera/incident_media_strip.dart';
import 'package:commencys/widgets/camera/kalceria_video_trimmer_bar.dart';
import 'package:commencys/widgets/profile/crop/profile_photo_crop_dialog.dart';
import 'package:commencys/widgets/receipt/evidence_video_control_bar.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/home/home_ticket_front_card.dart';
import 'package:commencys/widgets/sos/home/home_ticket_media_section.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_buffer_controller.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_part2_step.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

Uint8List _sampleMp4Bytes() => Uint8List.fromList([
      0x00, 0x00, 0x00, 0x18, ...'ftypisom'.codeUnits,
      0x00, 0x00, 0x02, 0x00, ...'isommp41'.codeUnits,
      0x00, 0x00, 0x00, 0x10, ...'moovvide'.codeUnits,
    ]);

Uint8List _sampleWebmVideoBytes() => Uint8List.fromList([
      0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81, 0x01,
      ...'V_VP9'.codeUnits, 0x00, 0x00,
    ]);

CapturedPhoto _dummyPhoto(int id, int sizeBytes) => CapturedPhoto(
      path: '/tmp/pic_$id.png', fileName: 'pic_$id.png',
      bytes: Uint8List(sizeBytes), base64Data: '', mimeType: 'image/png',
    );

Future<Uint8List> _solidPng(int w, int h) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF1D4ED8));
  final pic = rec.endRecording();
  final img = await pic.toImage(w, h);
  pic.dispose();
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bd!.buffer.asUint8List();
}

void main() {
  test('Video magic detection validates MP4/WebM and rejects fake HTML payloads', () {
    expect(detectCapturedVideoMimeType(_sampleMp4Bytes(), fileName: 'clip.mp4'), 'video/mp4');
    expect(detectCapturedVideoMimeType(_sampleWebmVideoBytes(), fileName: 'clip.webm'), 'video/webm');
    expect(detectCapturedVideoMimeType(Uint8List.fromList('<html>fake</html>'.codeUnits), fileName: 'evil.mp4'), isNull);
  });

  test('IncidentMediaAccumulator enforces 5-file and 10 MB cumulative upload caps', () {
    final acc = IncidentMediaAccumulator();
    for (var i = 1; i <= 5; i++) {
      expect(acc.tryAdd(_dummyPhoto(i, 1024 * 1024)), isTrue);
    }
    expect(acc.count, 5);
    expect(acc.tryAdd(_dummyPhoto(6, 512)), isFalse);
    expect(acc.quotaError, contains('5'));

    final bigAcc = IncidentMediaAccumulator();
    expect(bigAcc.tryAdd(_dummyPhoto(1, 6 * 1024 * 1024)), isTrue);
    expect(bigAcc.tryAdd(_dummyPhoto(2, 5 * 1024 * 1024)), isFalse);
    expect(bigAcc.quotaError, contains('10 MB'));
    bigAcc.removeAt(0);
    expect(bigAcc.tryAdd(_dummyPhoto(2, 5 * 1024 * 1024)), isTrue);
  });

  testWidgets('InformEvent Kamera button attaches captured photo/video directly with read-only preview (no Sesuaikan Foto / Sesuaikan Video editing)', (tester) async {
    final mp4 = _sampleMp4Bytes();
    late Uint8List samplePng;
    await tester.runAsync(() async { samplePng = await _solidPng(64, 64); });
    final media = MediaCaptureService(
      picker: (_) async => XFile.fromData(samplePng, name: 'lapangan.png', path: '/tmp/lapangan.png'),
      videoPicker: ({Duration? maxDuration}) async => XFile.fromData(mp4, name: 'lapangan.mp4', path: '/tmp/lapangan.mp4'),
    );
    final api = ApiClient(client: MockClient((req) async => http.Response(jsonEncode({'id': 'INC-VID-1', 'title': 'Tes', 'description': 'Desc', 'category': 'facility', 'urgency': 'P2', 'status': 'acknowledged', 'latitude': -6.36, 'longitude': 106.82, 'created_at': DateTime.now().toIso8601String(), 'video_url': '/api/media/abc', 'media_items': jsonDecode(req.body)['media_items'] ?? []}), 201)));
    final ctrl = InformEventBufferController(api: api, initialCategory: 'Fasilitas', initialStep: 1);
    ctrl.point = const LatLng(-6.36, 106.82);
    ctrl.confirmed = true;
    ctrl.titleController.text = 'Tiang Listrik Miring';
    ctrl.descController.text = 'Kabel rendah dekat sekolah';

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: InformEventPart2Step(controller: ctrl, mediaService: media)))));

    expect(find.text('Kamera'), findsOneWidget);
    expect(find.text('Foto'), findsNothing);

    // 1. Capture video -> attaches directly without any trimmer/editor popup
    await tester.tap(find.byKey(const Key('inform_photo_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Ambil Foto'), findsOneWidget);
    expect(find.text('Rekam Video'), findsOneWidget);
    expect(find.text('Pilih Gambar'), findsNothing);

    await tester.tap(find.byKey(const Key('camera_mode_video_btn')));
    await tester.pumpAndSettle();
    expect(ctrl.errorMessage, isNull);
    expect(find.byType(KalceriaVideoTrimmerBar), findsNothing);
    expect(ctrl.mediaItems.length, 1);
    expect(ctrl.mediaItems.first.isVideo, isTrue);

    // Tapping attached video opens read-only player (no trimmer), with single vertical knob, center play/pause, & mute toggle
    await tester.tap(find.byKey(const Key('incident_video_dur_text_0')));
    await tester.pumpAndSettle();
    expect(find.byType(KalceriaVideoTrimmerBar), findsNothing);
    expect(find.byType(EvidenceVideoControlBar), findsOneWidget);
    expect(find.byKey(const Key('evidence_video_play_pause_btn')), findsOneWidget);
    expect(find.byKey(const Key('evidence_video_mute_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('evidence_video_close_btn')));
    await tester.pumpAndSettle();

    // 2. Capture photo -> tapping attached photo opens read-only photo lightbox (NO Sesuaikan Foto crop editor!)
    await tester.tap(find.byKey(const Key('inform_photo_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photo_source_camera_btn')));
    await tester.pumpAndSettle();
    expect(ctrl.mediaItems.length, 2);
    await tester.tap(find.byKey(const Key('incident_photo_thumb_tap_1')));
    await tester.pumpAndSettle();
    expect(find.text('Sesuaikan Foto'), findsNothing);
    expect(find.byKey(const Key('avatar_crop_apply_btn')), findsNothing);
    expect(find.byKey(const Key('evidence_photo_close_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('evidence_photo_close_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('inform_photo_preview_box')), findsOneWidget);
    expect(find.byKey(const Key('incident_media_quota_label')), findsOneWidget);

    final created = await ctrl.submit();
    expect(created, isNotNull);
    expect(created!.hasVideo, isTrue);
    ctrl.dispose();
    api.dispose();
  });

  testWidgets('HomeTicketFrontCard and HomeTicketMediaSection arrange photo/video in square tiles and open frameless 25%-dimmed video lightbox', (tester) async {
    final inc = Incident(
      id: 'INC-V2', title: 'Banjir Lorong', description: 'Air naik', category: 'facility',
      urgency: 'P2', status: 'broadcast', latitude: -6.36, longitude: 106.82,
      createdAt: DateTime(2026, 11, 21, 10, 0), videoUrl: 'https://example.com/clip.mp4',
      mediaItems: const [
        {'kind': 'photo', 'url': 'assets/images/logo.png', 'file_name': 'foto.png'},
        {'kind': 'video', 'url': 'https://example.com/clip.mp4', 'file_name': 'banjir.mp4', 'duration_s': 14.0},
      ],
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: Column(children: [
        HomeTicketFrontCard(entry: HomeTicketEntry(incident: inc), index: 0, total: 1),
        const SizedBox(height: 12),
        HomeTicketMediaSection(incident: inc),
      ]))),
    ));

    expect(find.byIcon(Icons.videocam_rounded), findsAtLeastNWidgets(2));
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.text('Putar Video Bukti'), findsNothing);
    final photoBox = tester.getRect(find.byKey(const Key('home_ticket_photo_INC-V2')));
    final videoBox = tester.getRect(find.byKey(const Key('home_ticket_video_INC-V2_1')));
    expect(photoBox.width, closeTo(80.0, 0.5));
    expect(photoBox.height, closeTo(80.0, 0.5));
    expect(videoBox.width, closeTo(80.0, 0.5));
    expect(videoBox.height, closeTo(80.0, 0.5));

    await tester.tap(find.byKey(const Key('home_ticket_video_INC-V2_1')));
    await tester.pumpAndSettle();
    final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
    expect(barrier.color, const Color(0x40000000));
    expect(find.byKey(const Key('evidence_video_play_pause_btn')), findsOneWidget);
    expect(find.byKey(const Key('evidence_video_progress_track')), findsOneWidget);
    expect(find.byKey(const Key('evidence_video_progress_knob')), findsOneWidget);
    expect(find.byKey(const Key('evidence_video_mute_btn')), findsOneWidget);
    expect(find.text('00:00 / 00:14'), findsOneWidget);
    // Single vertical pill handle (taller than wide) & play/pause centered over video
    final knobSize = tester.getSize(find.byKey(const Key('evidence_video_progress_knob')));
    expect(knobSize.height, greaterThan(knobSize.width));
    final videoModalRect = tester.getRect(find.byType(ClipRRect).last);
    final playBtnCenter = tester.getCenter(find.byKey(const Key('evidence_video_play_pause_btn')));
    expect((playBtnCenter.dx - videoModalRect.center.dx).abs(), lessThanOrEqualTo(4.0));
    expect((playBtnCenter.dy - videoModalRect.center.dy).abs(), lessThanOrEqualTo(4.0));

    // Tap Play -> progresses & auto-dims center pause button after 2.2s idle; tapping video wakes it back to 1.0
    await tester.tap(find.byKey(const Key('evidence_video_play_pause_btn')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('evidence_video_progress_fill')), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('evidence_video_center_btn_opacity'))).opacity, 1.0);
    await tester.pump(const Duration(milliseconds: 2400));
    expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('evidence_video_center_btn_opacity'))).opacity, lessThan(0.5));
    await tester.tap(find.byKey(const Key('evidence_video_surface_tap')));
    await tester.pump();
    expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('evidence_video_center_btn_opacity'))).opacity, 1.0);

    // Toggle real Mute / Unmute
    expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);
    await tester.tap(find.byKey(const Key('evidence_video_mute_btn')));
    await tester.pump();
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

    final track = tester.getRect(find.byKey(const Key('evidence_video_progress_track')));
    await tester.drag(find.byKey(const Key('evidence_video_progress_track')), Offset(track.width * 0.4, 0));
    await tester.pump();
    await tester.tap(find.byKey(const Key('evidence_video_play_pause_btn')));
    await tester.pump();

    final closeBtn = find.byKey(const Key('evidence_video_close_btn'));
    expect(closeBtn, findsOneWidget);
    final closeRect = tester.getRect(closeBtn);
    expect(closeRect.top, lessThan(videoModalRect.top));
    expect(closeRect.right, greaterThan(videoModalRect.right));
    await tester.tap(closeBtn);
    await tester.pumpAndSettle();
  });

  testWidgets('Aspect-ratio resilience preserves full intact 1:1, 16:9, 9:16, and 21:9 photo dimensions without cropping or clamp errors', (tester) async {
    for (final dims in [(64, 64), (160, 90), (90, 160), (210, 60)]) {
      late Uint8List png;
      late CapturedPhoto encoded;
      CropImageDimensions? outDims;
      await tester.runAsync(() async {
        png = await _solidPng(dims.$1, dims.$2);
        encoded = await cropAndEncodePhoto(png, lockSquare: false, maxOutputPx: 1280, maxBytes: kMaxPhotoUploadBytes);
        outDims = await decodeImageDimensions(encoded.bytes);
      });
      expect(outDims?.width, dims.$1);
      expect(outDims?.height, dims.$2);

      CapturedPhoto? edited;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Builder(builder: (ctx) => ElevatedButton(
          onPressed: () async { edited = await showPhotoCropDialog(ctx, imageBytes: png, lockSquare: false); },
          child: const Text('Edit'),
        ))),
      ));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.undo_rounded), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.byIcon(Icons.send_rounded), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
      expect(find.text('Reset'), findsNothing);
      expect(find.text('Done'), findsNothing);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      });
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('avatar_crop_apply_btn')));
        for (var i = 0; i < 30 && edited == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      CropImageDimensions? editedDims;
      await tester.runAsync(() async {
        editedDims = await decodeImageDimensions(edited!.bytes);
      });
      expect(editedDims?.width, dims.$1);
      expect(editedDims?.height, dims.$2);
    }
  });

  testWidgets('Picture 1-4 camera frameless UI: aligned icon mode toggle, centered shutter, mobile-only flash/flip, red square rec, landscape adapt, & real video thumbnail', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    var vidMode = false;
    var zoom = 1;
    var flashOn = false;
    var flipTurns = 0;
    var recMuted = false;

    Widget buildFrame({required bool isMobile, required bool isRecording, required bool hasPreview}) => MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setSt) => WebCameraDialogFrame(
            videoView: const ColoredBox(color: Color(0xFF1E293B)),
            previewView: const ColoredBox(color: Color(0xFF1E293B)),
            inlineError: null,
            hasPreview: hasPreview,
            isVideoPreview: hasPreview,
            isRecording: isRecording,
            isRecordingMuted: recMuted,
            isVideoMode: vidMode,
            canCapture: true,
            showMobileHardwareControls: isMobile,
            canFlip: isMobile,
            hasFlash: isMobile,
            isFlashOn: flashOn,
            flipTurns: flipTurns,
            loading: false,
            recordingSeconds: 3.0,
            videoDurationSeconds: 11.0,
            videoPositionSeconds: 4.0,
            zoomLevel: zoom,
            onCropChanged: (_) {},
            onTrimChanged: (_, _, {activeHandle}) {},
            onSeekVideo: (_) {},
            onModeToggle: (v) => setSt(() => vidMode = v),
            onClose: () {},
            onToggleZoom: () => setSt(() => zoom = zoom == 1 ? 2 : 1),
            onTakePhoto: () {},
            onStartVideo: () {},
            onStopVideo: () {},
            onToggleFlash: () => setSt(() => flashOn = !flashOn),
            onFlip: () => setSt(() => flipTurns += 1),
            onRetry: () {},
            onRetake: () {},
            onEditRotate: () {},
            onTogglePlayPause: () {},
            onToggleMute: () {},
            onToggleRecordingMute: () => setSt(() => recMuted = !recMuted),
            onConfirm: () {},
          ),
        ),
      ),
    );

    // Desktop viewfinder: mode icons aligned with close X, dead-center shutter, flash/flip hidden.
    await tester.pumpWidget(buildFrame(isMobile: false, isRecording: false, hasPreview: false));
    await tester.pumpAndSettle();
    final closeCenter = tester.getCenter(find.byKey(const Key('web_camera_close_btn')));
    final photoTabCenter = tester.getCenter(find.byKey(const Key('camera_mode_photo_tab')));
    expect((closeCenter.dy - photoTabCenter.dy).abs(), lessThanOrEqualTo(6.0));
    expect(find.byKey(const Key('camera_mode_photo_icon')), findsOneWidget);
    expect(find.text('Foto'), findsNothing);
    expect(find.text('Video'), findsNothing);
    expect(find.byKey(const Key('camera_flash_btn')), findsNothing);
    expect(find.byKey(const Key('web_camera_flip_btn')), findsNothing);

    final dialogRect = tester.getRect(find.byType(Dialog));
    final shutterCenter = tester.getCenter(find.byKey(const Key('web_camera_shutter_btn')));
    expect((shutterCenter.dx - dialogRect.center.dx).abs(), lessThanOrEqualTo(2.0));

    await tester.tap(find.byKey(const Key('camera_zoom_btn')));
    await tester.pumpAndSettle();
    expect(find.text('2x'), findsOneWidget);

    // Mobile recording: flash & flip visible, recording mic mute toggle present, red square shutter, plain white 00:03 timer (no REC).
    await tester.pumpWidget(buildFrame(isMobile: true, isRecording: true, hasPreview: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('camera_flash_btn')), findsOneWidget);
    expect(find.byKey(const Key('web_camera_flip_btn')), findsOneWidget);
    expect(find.byKey(const Key('camera_record_mute_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('camera_record_mute_btn')));
    await tester.pump();
    expect(recMuted, isTrue);
    expect(find.text('00:03'), findsOneWidget);
    expect(find.textContaining('REC'), findsNothing);
    final innerDeco = tester.widget<AnimatedContainer>(find.byKey(const Key('camera_shutter_inner'))).decoration as BoxDecoration;
    expect(innerDeco.color, const Color(0xFFEF4444));

    // Video preview: read-only single-knob progress scrubber (no trimmer), center play/pause, mute button, no edit button, blue send confirm icon.
    await tester.pumpWidget(buildFrame(isMobile: false, isRecording: false, hasPreview: true));
    await tester.pumpAndSettle();
    expect(find.byType(KalceriaVideoTrimmerBar), findsNothing);
    expect(find.byKey(const Key('camera_edit_rotate_btn')), findsNothing);
    expect(find.byKey(const Key('camera_video_play_btn')), findsOneWidget);
    expect(find.byKey(const Key('evidence_video_mute_btn')), findsOneWidget);
    final scrubberRect = tester.getRect(find.byType(EvidenceVideoControlBar));
    final confirmRect = tester.getRect(find.byKey(const Key('camera_confirm_btn')));
    expect(scrubberRect.bottom, lessThanOrEqualTo(confirmRect.top + 8.0));
    expect(find.textContaining('Klip:'), findsNothing);
    expect(find.byIcon(Icons.send_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    // Picture 4: IncidentMediaStrip shows only X/10 MB at +30% size, turns red at >= 10 MB, and renders video thumbnailBytes.
    late Uint8List thumbPng;
    await tester.runAsync(() async { thumbPng = await _solidPng(64, 64); });
    final videoWithThumb = CapturedPhoto(
      path: '/tmp/clip.webm', fileName: 'clip.webm', bytes: Uint8List(1153434),
      base64Data: '', mimeType: 'video/webm', kind: CapturedMediaKind.video,
      durationSeconds: 3.0, thumbnailBytes: thumbPng,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: IncidentMediaStrip(items: [videoWithThumb], onRemoveAt: (_) {}),
      ),
    ));
    await tester.pumpAndSettle();
    final quotaText = tester.widget<Text>(find.byKey(const Key('incident_media_quota_label')));
    expect(quotaText.data, '1.1/10 MB');
    expect(quotaText.style?.fontSize, greaterThanOrEqualTo(14.0));
    expect(quotaText.style?.color, const Color(0xFF475569));
    expect(find.byKey(const Key('incident_video_thumb_img_0')), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: IncidentMediaStrip(items: [_dummyPhoto(1, 10 * 1024 * 1024)], onRemoveAt: (_) {}),
      ),
    ));
    await tester.pumpAndSettle();
    final maxQuotaText = tester.widget<Text>(find.byKey(const Key('incident_media_quota_label')));
    expect(maxQuotaText.data, '10.0/10 MB');
    expect(maxQuotaText.style?.color, const Color(0xFFDC2626));
    expect(maxQuotaText.style?.fontWeight, FontWeight.w700);
  });
}
