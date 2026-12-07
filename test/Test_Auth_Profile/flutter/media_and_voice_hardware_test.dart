import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/widgets/voice/voice_report_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import '../../Test_Support/flutter/auth_report_fakes.dart';

void main() {
  test(
    'MediaCaptureService detects JPEG/PNG/WEBP magic bytes and rejects empty, >5MB, or spoofed payloads',
    () async {
      expect(
        MediaCaptureService.detectImageMimeType(
          Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
        ),
        'image/jpeg',
      );
      expect(
        MediaCaptureService.detectImageMimeType(samplePngBytes()),
        'image/png',
      );
      expect(
        MediaCaptureService.detectImageMimeType(
          Uint8List.fromList([
            0x52,
            0x49,
            0x46,
            0x46,
            0,
            0,
            0,
            0,
            0x57,
            0x45,
            0x42,
            0x50,
          ]),
        ),
        'image/webp',
      );

      // Empty bytes rejected
      final emptyService = MediaCaptureService(
        picker: (_) async => XFile.fromData(
          Uint8List(0),
          name: 'empty.png',
          mimeType: 'image/png',
        ),
      );
      await expectLater(
        () => emptyService.capturePhoto(source: ImageSource.camera),
        throwsA(
          isA<MediaCaptureException>().having(
            (e) => e.kind,
            'kind',
            MediaCaptureFailureKind.emptyCapture,
          ),
        ),
      );

      // > 5MB rejected
      final oversized = Uint8List(5 * 1024 * 1024 + 10)
        ..[0] = 0xFF
        ..[1] = 0xD8
        ..[2] = 0xFF;
      final bigService = MediaCaptureService(
        picker: (_) async => XFile.fromData(oversized, name: 'big.jpg'),
      );
      await expectLater(
        () => bigService.capturePhoto(source: ImageSource.gallery),
        throwsA(
          isA<MediaCaptureException>().having(
            (e) => e.kind,
            'kind',
            MediaCaptureFailureKind.tooLarge,
          ),
        ),
      );

      // Unsupported spoofed file rejected
      final htmlService = MediaCaptureService(
        picker: (_) async => XFile.fromData(
          Uint8List.fromList('<html/>'.codeUnits),
          name: 'hack.bin',
        ),
      );
      await expectLater(
        () => htmlService.capturePhoto(source: ImageSource.gallery),
        throwsA(
          isA<MediaCaptureException>().having(
            (e) => e.kind,
            'kind',
            MediaCaptureFailureKind.unsupportedFormat,
          ),
        ),
      );
    },
  );

  testWidgets(
    'MediaCaptureService triggers HardwarePermissionDialog on camera denial and succeeds on retry',
    (tester) async {
      var attempt = 0;
      final service = MediaCaptureService(
        picker: (_) async {
          attempt += 1;
          if (attempt == 1) {
            throw PlatformException(
              code: 'camera_access_denied',
              message: 'Denied',
            );
          }
          return XFile.fromData(
            samplePngBytes(),
            name: 'ok.png',
            path: '/tmp/ok.png',
          );
        },
      );

      CapturedPhoto? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await service.capturePhotoWithPermissionGate(
                    ctx,
                    source: ImageSource.camera,
                  );
                },
                child: const Text('Capture'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Capture'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Kamera'), findsWidgets);

      await tester.tap(find.text('Izinkan & Coba Lagi'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(attempt, 2);
      expect(result?.mimeType, 'image/png');
      expect(result?.bytes, samplePngBytes());
    },
  );

  testWidgets(
    'VoiceReportDialog records real elapsed time, amplitude, pause/resume, and returns base64 + mime',
    (tester) async {
      final recorder = FakeAudioRecorder();
      String? outDuration;
      String? outAudio;
      String? outMime;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoiceReportDialog(
              recorder: recorder,
              onCanceled: () {},
              onSubmittedWithAudioMime: (d, a, m) {
                outDuration = d;
                outAudio = a;
                outMime = m;
              },
            ),
          ),
        ),
      );

      await tester.pump();
      expect(recorder.startCount, 1);

      // Let timers tick and drive amplitude changes
      recorder.currentDb = -6.0;
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('00:02'), findsOneWidget);

      // Pause -> clock halts while paused -> Resume -> Submit
      await tester.tap(find.byIcon(Icons.pause));
      await tester.pump();
      expect(recorder.pauseCount, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('00:02'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump();
      expect(recorder.resumeCount, 1);

      await tester.tap(find.byIcon(Icons.send));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      for (var i = 0; i < 20 && outDuration == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(recorder.stopCount, 1);
      expect(outDuration, '00:02');
      expect(outAudio, isNotNull);
      expect(outAudio, isNotEmpty);
      expect(outMime, isNotEmpty);

      await recorder.dispose();
    },
  );
}
