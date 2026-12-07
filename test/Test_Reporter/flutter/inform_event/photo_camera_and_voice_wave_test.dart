import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:commencys/services/api/api_http_exception.dart';
import 'package:commencys/services/audio/audio_playback_interface.dart';
import 'package:commencys/services/audio/incident_audio_player_service.dart';
import 'package:commencys/services/audio/voice_waveform_extractor.dart';
import 'package:commencys/services/media/crop_image_encoder.dart';
import 'package:commencys/services/media/photo_filename_formatter.dart';
import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/widgets/receipt/voice_note_waveform.dart';
import 'package:commencys/widgets/receipt/voice_note_waveform_track.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_buffer_chrome.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_submit_helper.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_media_preview_boxes.dart';
import 'package:commencys/widgets/voice/voice_waveform_bar.dart';
import 'package:commencys/widgets/voice/voice_waveform_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

class _LocalAudioBackend implements AudioPlaybackBackend {
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();
  final _err = StreamController<String>.broadcast();
  void emitProgress(Duration p, Duration d) { _dur.add(d); _pos.add(p); }
  @override Stream<Duration> get onPositionChanged => _pos.stream;
  @override Stream<Duration> get onDurationChanged => _dur.stream;
  @override Stream<void> get onComplete => _done.stream;
  @override Stream<String> get onError => _err.stream;
  @override Future<void> play(String url, {String? authorizationHeader}) async {}
  @override Future<void> pause() async {}
  @override Future<void> resume() async {}
  @override Future<void> seek(Duration position) async { _pos.add(position); }
  @override Future<void> stop() async {}
  @override Future<void> dispose() async { await _pos.close(); await _dur.close(); await _done.close(); await _err.close(); }
}

void main() {
  testWidgets(
    'InformPhotoPreviewBox renders only photo, upper-right X, and exact-width truncated filename without Crop/Foto siap chrome',
    (tester) async {
      final pngBytes = samplePngBytes();
      final photo = CapturedPhoto(
        path: 'blob:http://127.0.0.1:8080/8e9f2c1a-4b3d-1111',
        fileName: 'jp_long_evidence_photo_2026.png',
        bytes: pngBytes,
        base64Data: base64Encode(pngBytes),
        mimeType: 'image/png',
      );
      var removed = false;
      var recropped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.white,
            body: Center(
              child: InformPhotoPreviewBox(
                photo: photo,
                onRecrop: () => recropped = true,
                onRemove: () => removed = true,
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('Foto siap'), findsNothing);
      expect(find.textContaining('Ketuk gambar'), findsNothing);
      expect(find.text('Crop Foto'), findsNothing);

      final imgRect = tester.getRect(find.byType(Image));
      expect(imgRect.width, 80.0);
      await tester.tap(find.byType(Image));
      await tester.pump();
      expect(recropped, isFalse);

      final removeBtn = find.byKey(const Key('inform_photo_remove_btn'));
      expect(removeBtn, findsOneWidget);
      final removeCircle = find.descendant(of: removeBtn, matching: find.byIcon(Icons.close_rounded));
      final closeCenter = tester.getCenter(removeCircle);
      expect(closeCenter.dy, greaterThanOrEqualTo(imgRect.top));
      expect(closeCenter.dy, lessThanOrEqualTo(imgRect.top + 24.0));
      expect(closeCenter.dx, greaterThanOrEqualTo(imgRect.right - 24.0));
      expect(closeCenter.dx, lessThanOrEqualTo(imgRect.right));

      final textWidget = tester.widget<Text>(find.byType(Text).first);
      final shownText = textWidget.data ?? '';
      expect(textWidget.style?.fontFamily, 'Arial');
      expect(shownText, startsWith('jp'));
      expect(shownText, contains('..'));
      expect(shownText, endsWith('.png'));
      expect(shownText == shownText.toUpperCase(), isFalse);
      final textRect = tester.getRect(find.text(shownText));
      expect(textRect.width, 80.0);
      expect(textRect.top, greaterThan(imgRect.bottom));

      await tester.tap(removeBtn);
      await tester.pump();
      expect(removed, isTrue);
    },
  );

  test('MediaCaptureService and cropAndEncodePhoto keep original filename cleanly instead of blob UUID', () async {
    final svc = MediaCaptureService(
      picker: (_) async => XFile.fromData(
        samplePngBytes(),
        path: '/tmp/jp_camera_shot.png',
      ),
    );
    final raw = await svc.capturePhoto(source: ImageSource.gallery);
    expect(raw?.fileName, 'jp_camera_shot.png');
    expect(
      resolvePhotoFileName(
        fileName: 'jp_web_upload.jpg',
        path: 'blob:http://127.0.0.1:8080/fake-blob-id',
        mimeType: 'image/jpeg',
      ),
      'jp_web_upload.jpg',
    );
    expect(
      resolvePhotoFileName(
        fileName: null,
        path: 'blob:http://127.0.0.1:8080/fake-blob-id',
        mimeType: 'image/png',
      ),
      'foto.png',
    );

    final cropped = await cropAndEncodePhoto(
      raw!.bytes,
      sourcePath: raw.path,
      sourceFileName: 'jp_camera_shot.jpg',
    );
    expect(cropped.fileName, 'jp_camera_shot.png');
    expect(
      fitMiddleTruncatedFileName('jp_very_long_incident_image.png', maxWidth: 80),
      allOf(startsWith('jp'), contains('..'), endsWith('.png')),
    );
  });

  test('NavyRollingWavePainter renders continuous non-dashed forward waveform path and scales dynamically with mic amplitude', () async {
    Future<({int paintedCols, int minY, int maxY, int centerBaselinePixels})> rasterize(double amp) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final painter = NavyRollingWavePainter(
        samples: List<double>.filled(64, amp),
        isActive: true,
        phaseShift: () => 0.4,
        navyColor: VoiceWaveformBar.waveNavyColor,
      );
      painter.paint(canvas, const Size(240, 112));
      final pic = recorder.endRecording();
      final img = await pic.toImage(240, 112);
      final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;

      var paintedCols = 0;
      var minY = 112;
      var maxY = -1;
      var centerBaselinePixels = 0;
      for (var x = 12; x < 228; x++) {
        var colHasInk = false;
        for (var y = 0; y < 112; y++) {
          final alpha = data.getUint8((y * 240 + x) * 4 + 3);
          if (alpha > 120) {
            colHasInk = true;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
            if (y == 56) centerBaselinePixels++;
          }
        }
        if (colHasInk) paintedCols++;
      }
      img.dispose();
      pic.dispose();
      return (paintedCols: paintedCols, minY: minY, maxY: maxY, centerBaselinePixels: centerBaselinePixels);
    }

    final quiet = await rasterize(0.05);
    final loud = await rasterize(0.88);
    expect(quiet.maxY - quiet.minY, lessThanOrEqualTo(8));
    expect(loud.paintedCols, greaterThanOrEqualTo(210));
    expect(loud.maxY - loud.minY, greaterThan((quiet.maxY - quiet.minY) + 35));

    final micHistory = List<double>.generate(96, (i) => (i >= 28 && i < 68) ? 0.92 : 0.05);
    final rawB64 = base64Encode(List<int>.generate(240, (i) => (i * 37) & 0xFF));
    VoiceWaveformRegistry.instance.registerRecordedAudio(
      base64Data: rawB64,
      micSamples: micHistory,
    );
    final playbackBars = buildVoiceWaveformBars(
      'incident-voice-1',
      voiceUrl: 'data:audio/webm;base64,$rawB64',
    );
    expect(playbackBars.length, 48);
    expect(playbackBars[24], greaterThan(playbackBars[2] + 10.0));
    expect(playbackBars[24], greaterThan(playbackBars[45] + 10.0));
  });

  testWidgets(
    'InformVoicePreviewBox spans wide forward Instagram bars without phantom shadow, tightens Play/X, updates duration on drag, & propagates 1m slower than 3s',
    (tester) async {
      final backend1m = _LocalAudioBackend();
      final player1m = IncidentAudioPlayerService(backend: backend1m);
      final backend3s = _LocalAudioBackend();
      final player3s = IncidentAudioPlayerService(backend: backend3s);
      addTearDown(() async {
        player1m.dispose();
        player3s.dispose();
        await backend1m.dispose();
        await backend3s.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 340,
              child: InformVoicePreviewBox(
                duration: '01:00',
                voiceData: base64Encode([1, 2, 3, 4]),
                audioPlayer: player1m,
                onRemove: () {},
              ),
            ),
          ),
        ),
      );

      final trackRect = tester.getRect(find.byType(VoiceWaveformBarsTrack));
      expect(trackRect.width, greaterThan(180));
      final playRect = tester.getRect(find.byIcon(Icons.play_arrow));
      expect(trackRect.left - playRect.right, lessThan(20));

      // Drag down & move horizontally on a 1-minute note -> live duration updates cleanly with drag.
      final drag = await tester.startGesture(Offset(trackRect.left + trackRect.width * 0.25, trackRect.center.dy));
      await tester.pump();
      expect(find.text('00:15'), findsOneWidget);
      await drag.moveBy(Offset(trackRect.width * 0.25, 0));
      await tester.pump();
      expect(find.text('00:30'), findsOneWidget);
      await drag.up();
      await tester.pump();
      expect(player1m.isPlaying, isTrue);
      expect(player1m.position.inSeconds, inInclusiveRange(28, 32));

      // Even if a bogus short chunk duration (< 1s) arrives for a 01:00 clip, effDur preserves 01:00 so propagation is 20x slower than 00:03.
      await player1m.seek(const Duration(seconds: 1));
      backend1m.emitProgress(const Duration(seconds: 1), const Duration(milliseconds: 500));
      await tester.pump();
      await player3s.togglePlay(voiceId: 'short-3s', url: 'data:audio/webm;base64,AQID');
      backend3s.emitProgress(const Duration(seconds: 1), const Duration(seconds: 3));
      await tester.pump();
      final row1m = tester.widget<VoiceNoteWaveformRow>(find.byType(VoiceNoteWaveformRow));
      expect(row1m.activeDuration, const Duration(minutes: 1));
      expect(row1m.progress, closeTo(1 / 60, 0.002));
      expect(player3s.position.inMilliseconds / 3000.0, closeTo(1 / 3, 0.002));

      // Rasterize VoiceWaveformBarsTrack after seek to 00:30 (50%) inside tester.runAsync to prove zero phantom shadow bars.
      await player1m.seek(const Duration(seconds: 30));
      await tester.pump();
      final painterWidget = find.descendant(of: find.byType(VoiceWaveformBarsTrack), matching: find.byType(CustomPaint));
      final cp = tester.widget<CustomPaint>(painterWidget).painter!;
      final scan = (await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        final canvas = Canvas(rec);
        cp.paint(canvas, const Size(200, 28));
        final pic = rec.endRecording();
        final img = await pic.toImage(200, 28);
        final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        int darkNavyAt(int x) {
          var hits = 0;
          for (var y = 0; y < 28; y++) {
            final i = (y * 200 + x) * 4;
            if (rgba.getUint8(i + 3) > 220) hits++;
          }
          return hits;
        }
        var leftDarkCols = 0;
        var rightDarkCols = 0;
        for (var x = 0; x < 95; x++) {
          if (darkNavyAt(x) > 0) leftDarkCols++;
        }
        for (var x = 105; x < 200; x++) {
          if (darkNavyAt(x) > 0) rightDarkCols++;
        }
        img.dispose();
        pic.dispose();
        return (leftDarkCols: leftDarkCols, rightDarkCols: rightDarkCols);
      }))!;
      expect(scan.leftDarkCols, greaterThan(15));
      expect(scan.rightDarkCols, 0);
    },
  );

  testWidgets(
    'InformEventErrorBanner renders cropped active-report message without outer box, non-bold body, and bold code only',
    (tester) async {
      final errMsg = formatInformEventErrorMessage(
        StateError('Anda sudah memiliki laporan aktif (DMNDND). Selesaikan terlebih dahulu sebelum mengirim laporan baru.'),
      );
      expect(errMsg, 'Anda sudah memiliki laporan aktif (DMNDND). Selesaikan terlebih dahulu sebelum membuat laporan baru.');

      final httpMsg = formatInformEventErrorMessage(
        ApiHttpException(statusCode: 409, responseBody: '{"detail":"Active incident already exists (DM03TRIAWA). Resolve it before sending another."}'),
      );
      expect(httpMsg, 'Anda sudah memiliki laporan aktif (DM03TRIAWA). Selesaikan terlebih dahulu sebelum membuat laporan baru.');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.white,
            body: InformEventErrorBanner(message: errMsg),
          ),
        ),
      );
      expect(find.byType(Container), findsNothing);
      final rich = tester.widget<RichText>(find.byType(RichText));
      final root = rich.text as TextSpan;
      expect(root.toPlainText(), errMsg);
      final leaves = <TextSpan>[];
      root.visitChildren((span) {
        if (span is TextSpan && span.text != null) leaves.add(span);
        return true;
      });
      expect(leaves.map((s) => s.text).join(), errMsg);
      expect(leaves[0].style?.fontWeight, isNot(FontWeight.w700));
      expect(leaves[1].text, 'DMNDND');
      expect(leaves[1].style?.fontWeight, FontWeight.w700);
      expect(leaves[2].style?.fontWeight, isNot(FontWeight.w700));
    },
  );
}
