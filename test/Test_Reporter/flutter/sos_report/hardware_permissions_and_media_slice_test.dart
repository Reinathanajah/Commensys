import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:commencys/services/audio/audio_playback_backend.dart';
import 'package:commencys/services/audio/incident_audio_player_service.dart';
import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/widgets/permissions/hardware_permission_dialog.dart';
import 'package:commencys/widgets/receipt/voice_note_player_tile.dart';
import 'package:commencys/widgets/voice/voice_report_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';

class _RecordingStubAudioRecorder implements AudioRecorder {
  bool granted = true;
  bool recording = false;
  bool paused = false;
  double currentDb = -16.0;
  int pauseCalls = 0;
  int resumeCalls = 0;
  String? outputPath;
  String? lastStartedPath;
  bool disposed = false;
  bool throwOnPause = false;

  @override
  Future<bool> hasPermission({bool request = true}) async => granted;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    recording = true;
    paused = false;
    lastStartedPath = path;
    if (outputPath == null && path.isNotEmpty) {
      File(path).writeAsBytesSync([
        0x00,
        0x00,
        0x00,
        0x18,
        0x66,
        0x74,
        0x79,
        0x70,
        0x01,
      ]);
      outputPath = path;
    }
  }

  @override
  Future<void> pause() async {
    if (throwOnPause) throw StateError('Platform pause unavailable');
    pauseCalls += 1;
    paused = true;
    recording = false;
  }

  @override
  Future<void> resume() async {
    resumeCalls += 1;
    paused = false;
    recording = true;
  }

  @override
  Future<bool> isRecording() async => recording;

  @override
  Future<bool> isPaused() async => paused;

  @override
  Future<Amplitude> getAmplitude() async =>
      Amplitude(current: currentDb, max: 0);

  @override
  Future<String?> stop() async {
    recording = false;
    paused = false;
    return outputPath;
  }

  @override
  Future<void> cancel() async {
    recording = false;
    paused = false;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAudioPlaybackBackend implements AudioPlaybackBackend {
  final _posCtrl = StreamController<Duration>.broadcast();
  final _durCtrl = StreamController<Duration>.broadcast();
  final _doneCtrl = StreamController<void>.broadcast();
  final _errCtrl = StreamController<String>.broadcast();

  final List<String> playedUrls = [];
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;

  @override
  Stream<Duration> get onPositionChanged => _posCtrl.stream;

  @override
  Stream<Duration> get onDurationChanged => _durCtrl.stream;

  @override
  Stream<void> get onComplete => _doneCtrl.stream;

  @override
  Stream<String> get onError => _errCtrl.stream;

  void emitDuration(Duration d) => _durCtrl.add(d);
  void emitPosition(Duration p) => _posCtrl.add(p);
  void emitComplete() => _doneCtrl.add(null);
  void emitError(String msg) => _errCtrl.add(msg);

  @override
  Future<void> play(String url, {String? authorizationHeader}) async {
    playedUrls.add(url);
  }

  @override
  Future<void> pause() async => pauseCount += 1;

  @override
  Future<void> resume() async => resumeCount += 1;

  @override
  Future<void> seek(Duration position) async => _posCtrl.add(position);

  @override
  Future<void> stop() async => stopCount += 1;

  @override
  Future<void> dispose() async {
    await _posCtrl.close();
    await _durCtrl.close();
    await _doneCtrl.close();
    await _errCtrl.close();
  }
}

void main() {
  final png1x1 = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2IoAAAAASUVORK5CYII=',
  );

  group('INT10 HardwarePermissionDialog & MediaCaptureService Functional Slices', () {
    testWidgets(
      'HardwarePermissionDialog displays camera & mic actions cleanly without fake fallback',
      (tester) async {
        var openedSettings = false;
        bool? lastResult;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Column(
                  children: [
                    ElevatedButton(
                      onPressed: () async {
                        lastResult = await HardwarePermissionDialog.show(
                          ctx,
                          kind: HardwareKind.camera,
                          onOpenSettings: () => openedSettings = true,
                        );
                      },
                      child: const Text('Cam Gate'),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        lastResult = await HardwarePermissionDialog.show(
                          ctx,
                          kind: HardwareKind.microphone,
                        );
                      },
                      child: const Text('Mic Gate'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Camera gate -> Pengaturan opens settings and returns false
        await tester.tap(find.text('Cam Gate'));
        await tester.pumpAndSettle();
        expect(find.text('Izin Kamera Diperlukan'), findsOneWidget);
        await tester.tap(find.text('Pengaturan'));
        await tester.pumpAndSettle();
        expect(openedSettings, isTrue);
        expect(lastResult, isFalse);

        // Microphone gate -> Izinkan & Coba Lagi returns true
        await tester.tap(find.text('Mic Gate'));
        await tester.pumpAndSettle();
        expect(find.text('Izin Mikrofon Diperlukan'), findsOneWidget);
        await tester.tap(find.text('Izinkan & Coba Lagi'));
        await tester.pumpAndSettle();
        expect(lastResult, isTrue);
      },
    );

    test(
      'MediaCaptureService classifies hardware errors and validates real photo bytes/size/MIME',
      () async {
        final dir = Directory.systemTemp.createTempSync(
          'commencys_int10_media_',
        );
        addTearDown(() => dir.deleteSync(recursive: true));

        final validPng = File('${dir.path}/sample.png')
          ..writeAsBytesSync(png1x1);
        final emptyFile = File('${dir.path}/empty.png')
          ..writeAsBytesSync(const []);
        final badFormat = File('${dir.path}/bad.bin')
          ..writeAsBytesSync(utf8.encode('not-an-image'));

        expect(MediaCaptureService.detectImageMimeType(png1x1), 'image/png');
        expect(
          MediaCaptureService.classifyPlatformError(
            PlatformException(code: 'camera_access_denied'),
          ).kind,
          MediaCaptureFailureKind.permissionDenied,
        );
        expect(
          MediaCaptureService.classifyPlatformError(
            PlatformException(code: 'no_available_camera'),
          ).kind,
          MediaCaptureFailureKind.deviceNotFound,
        );
        expect(
          MediaCaptureService.classifyPlatformError(
            PlatformException(code: 'camera_in_use'),
          ).kind,
          MediaCaptureFailureKind.hardwareBusy,
        );

        final okSvc = MediaCaptureService(
          picker: (_) async => XFile(validPng.path),
        );
        final captured = await okSvc.capturePhoto(source: ImageSource.camera);
        expect(captured, isNotNull);
        expect(captured!.mimeType, 'image/png');
        expect(captured.bytes, png1x1);

        final emptySvc = MediaCaptureService(
          picker: (_) async => XFile(emptyFile.path),
        );
        await expectLater(
          () => emptySvc.capturePhoto(source: ImageSource.gallery),
          throwsA(
            isA<MediaCaptureException>().having(
              (e) => e.kind,
              'kind',
              MediaCaptureFailureKind.emptyCapture,
            ),
          ),
        );

        final unsupportedSvc = MediaCaptureService(
          picker: (_) async => XFile(badFormat.path),
        );
        await expectLater(
          () => unsupportedSvc.capturePhoto(source: ImageSource.gallery),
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
      'capturePhotoWithPermissionGate prompts HardwarePermissionDialog on denial and retries',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync(
          'commencys_int10_perm_',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final validPng = File('${dir.path}/retry.png')
          ..writeAsBytesSync(png1x1);

        var attempts = 0;
        final svc = MediaCaptureService(
          picker: (_) async {
            attempts += 1;
            if (attempts == 1) {
              throw PlatformException(code: 'camera_access_denied');
            }
            return XFile(validPng.path);
          },
        );

        CapturedPhoto? result;
        final captureDone = Completer<void>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () async {
                    try {
                      result = await svc.capturePhotoWithPermissionGate(
                        ctx,
                        source: ImageSource.camera,
                      );
                    } finally {
                      if (!captureDone.isCompleted) captureDone.complete();
                    }
                  },
                  child: const Text('Ambil Foto'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Ambil Foto'));
        await tester.pumpAndSettle();

        expect(find.text('Izin Kamera Diperlukan'), findsOneWidget);
        await tester.tap(find.text('Izinkan & Coba Lagi'));
        await tester.pumpAndSettle();
        for (var i = 0; i < 20 && !captureDone.isCompleted; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }

        expect(attempts, 2);
        expect(result?.mimeType, 'image/png');
      },
    );
  });

  group('INT10 VoiceReportDialog & Real Audio Playback Slices', () {
    testWidgets(
      'VoiceReportDialog refuses fake submit when denied, opens guide & submits real bytes when granted',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync(
          'commencys_int10_voice_',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final audioFile = File('${dir.path}/rec.m4a')
          ..writeAsBytesSync([
            0x00,
            0x00,
            0x00,
            0x18,
            0x66,
            0x74,
            0x79,
            0x70,
            0x6D,
            0x70,
            0x34,
            0x32,
            0x01,
          ]);

        final recorder = _RecordingStubAudioRecorder()
          ..granted = false
          ..outputPath = audioFile.path;

        String? submittedDuration;
        String? submittedAudio;
        String? submittedMime;
        final submittedDone = Completer<void>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VoiceReportDialog(
                recorder: recorder,
                onCanceled: () {},
                onSubmittedWithAudioMime: (dur, data, mime) {
                  submittedDuration = dur;
                  submittedAudio = data;
                  submittedMime = mime;
                  if (!submittedDone.isCompleted) submittedDone.complete();
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.textContaining('Izin mikrofon diperlukan'), findsOneWidget);

        // Sending while permission denied is blocked & shows warning rather than fake submit
        await tester.tap(find.byTooltip('Kirim Catatan Suara'));
        await tester.pump();
        expect(submittedAudio, isNull);
        expect(
          find.textContaining('Aktifkan izin mikrofon lalu tekan Coba Lagi'),
          findsOneWidget,
        );

        // Grant permission and open Panduan Izin -> Izinkan & Coba Lagi
        recorder.granted = true;
        await tester.tap(find.text('Panduan Izin'));
        await tester.pumpAndSettle();
        expect(find.text('Izin Mikrofon Diperlukan'), findsOneWidget);
        await tester.tap(find.text('Izinkan & Coba Lagi'));
        await tester.pumpAndSettle();

        // Pause & resume verify real recorder controls
        await tester.tap(find.byTooltip('Jeda Rekaman'));
        await tester.pump();
        expect(recorder.pauseCalls, 1);
        await tester.tap(find.byTooltip('Lanjutkan Rekaman'));
        await tester.pump();
        expect(recorder.resumeCalls, 1);

        // Wait ~1s tick & submit encoded MP4 bytes cleanly; pump until async File I/O finishes
        final expectedAudioB64 = base64Encode(audioFile.readAsBytesSync());
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byTooltip('Kirim Catatan Suara'));
        await tester.pump();
        for (var i = 0; i < 40 && !submittedDone.isCompleted; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }

        expect(submittedDuration, isNotNull);
        expect(submittedMime, 'audio/mp4');
        expect(submittedAudio, expectedAudioB64);
        expect(recorder.lastStartedPath, contains(Directory.systemTemp.path));
        expect(audioFile.existsSync(), isFalse);
      },
    );

    testWidgets(
      'VoiceNotePlayerTile reflects real backend stream position/duration & errors (zero fake progress)',
      (tester) async {
        final backend = _FakeAudioPlaybackBackend();
        final player = IncidentAudioPlayerService(backend: backend);
        addTearDown(() async {
          player.dispose();
          await backend.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  VoiceNotePlayerTile(
                    voiceId: 'INC-10',
                    voiceUrl: 'http://127.0.0.1:8000/api/media/abc',
                    voiceDuration: '00:12',
                    audioPlayer: player,
                  ),
                  const VoiceNotePlayerTile(
                    voiceId: 'INC-NO-URL',
                    voiceDuration: '00:05',
                  ),
                ],
              ),
            ),
          ),
        );

        expect(find.text('00:12'), findsOneWidget);
        expect(find.text('00:05'), findsOneWidget);

        // Tapping no-url tile without player shows honest server status SnackBar (no fake 0.65 jump)
        await tester.tap(find.byIcon(Icons.play_arrow).last);
        await tester.pump();
        expect(
          find.text('Audio tercatat pada server dan menunggu unduhan media.'),
          findsOneWidget,
        );

        // Tapping real tile calls backend play and reflects real emitted position/duration
        await tester.tap(find.byIcon(Icons.play_arrow).first);
        await tester.pump();
        expect(backend.playedUrls, ['http://127.0.0.1:8000/api/media/abc']);

        backend.emitDuration(const Duration(seconds: 12));
        backend.emitPosition(const Duration(seconds: 4));
        await tester.pump();
        expect(find.text('00:04'), findsOneWidget);
        expect(find.textContaining(' / '), findsNothing);
        expect(find.byIcon(Icons.pause), findsOneWidget);

        // Pause & complete reset cleanly to total duration
        await tester.tap(find.byIcon(Icons.pause));
        await tester.pump();
        expect(backend.pauseCount, 1);
        expect(find.text('00:12'), findsOneWidget);

        backend.emitError('Stream audio gagal dibuka');
        await tester.pump();
        expect(find.text('Stream audio gagal dibuka'), findsOneWidget);
      },
    );

    testWidgets(
      'INT10-PART-A: HardwarePermissionDialog selalu tampilkan Pengaturan & Voice ticker tunggu start',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: HardwarePermissionDialog(kind: HardwareKind.microphone),
            ),
          ),
        );
        expect(find.text('Pengaturan'), findsOneWidget);

        final deniedRecorder = _RecordingStubAudioRecorder()..granted = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VoiceReportDialog(
                recorder: deniedRecorder,
                onSubmitted: (_) {},
                onCanceled: () {},
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 3));
        expect(find.text('00:00'), findsOneWidget);

        final faultyRecorder = _RecordingStubAudioRecorder()
          ..throwOnPause = true;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VoiceReportDialog(
                key: const ValueKey('faulty_voice'),
                recorder: faultyRecorder,
                onSubmitted: (_) {},
                onCanceled: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.tap(find.byIcon(Icons.pause));
        await tester.pump();
        expect(find.byIcon(Icons.pause), findsOneWidget);
        expect(find.byIcon(Icons.play_arrow), findsNothing);
      },
    );
  });
}
