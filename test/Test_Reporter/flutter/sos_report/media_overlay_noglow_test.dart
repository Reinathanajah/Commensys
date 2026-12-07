import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/widgets/permissions/hardware_permission_dialog.dart';
import 'package:commencys/widgets/pipeline/pipeline_status_panel.dart';
import 'package:commencys/widgets/sos/home/home_ticket_media_section.dart';
import 'package:commencys/widgets/sos/overlays/sos_countdown_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

class _NoopLocationService extends LocationService {
  @override
  Future<LocationAccess> checkAccess() async => LocationAccess.ready;
}

void main() {
  test(
    'MediaCaptureService classifies permission & hardware errors cleanly',
    () {
      final denied = MediaCaptureService.classifyPlatformError(
        PlatformException(
          code: 'camera_access_denied',
          message: 'Denied by user',
        ),
      );
      expect(denied.kind, MediaCaptureFailureKind.permissionDenied);

      final missing = MediaCaptureService.classifyPlatformError(
        PlatformException(code: 'camera_unavailable', message: 'No camera'),
      );
      expect(missing.kind, MediaCaptureFailureKind.deviceNotFound);

      final busy = MediaCaptureService.classifyPlatformError(
        PlatformException(code: 'hardware_busy', message: 'Camera in_use'),
      );
      expect(busy.kind, MediaCaptureFailureKind.hardwareBusy);
    },
  );

  testWidgets(
    'capturePhotoWithPermissionGate prompts HardwarePermissionDialog on denial and retries',
    (tester) async {
      var attempts = 0;
      final pngBytes = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x01,
      ]);
      final service = MediaCaptureService(
        picker: (_) async {
          attempts += 1;
          if (attempts == 1) {
            throw PlatformException(
              code: 'camera_access_denied',
              message: 'User denied',
            );
          }
          return XFile.fromData(pngBytes, name: 'photo.png');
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
                child: const Text('Ambil Foto'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Ambil Foto'));
      await tester.pumpAndSettle();

      expect(find.byType(HardwarePermissionDialog), findsOneWidget);
      expect(find.text('Izin Kamera Diperlukan'), findsOneWidget);

      await tester.tap(find.text('Izinkan & Coba Lagi'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(result, isNotNull);
      expect(result!.mimeType, 'image/png');
    },
  );

  test(
    'LiveLocationController validates finite coordinates and retries after transient error',
    () async {
      var failFirst = true;
      var postCalls = 0;
      final client = MockClient((request) async {
        postCalls += 1;
        if (failFirst) {
          failFirst = false;
          return http.Response('{"detail":"offline"}', 503);
        }
        return http.Response(
          jsonEncode({
            'user_id': 'u1',
            'username': 'wahibjosh',
            'role': 'reporter',
            'latitude': -6.365,
            'longitude': 106.831,
          }),
          200,
        );
      });
      final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: client);
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = const AuthSession(
          accessToken: 'tok-test',
          userId: 'u1',
          username: 'wahibjosh',
          displayName: 'Wahib',
          role: 'reporter',
          roleOrDefault: 'reporter',
          phone: '+62811',
          email: 'w@ui.ac.id',
          verified: true,
        );
      final controller = LiveLocationController(
        locationService: _NoopLocationService(),
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );

      // Non-finite point must be ignored cleanly
      await controller.setManualPoint(const LatLng(double.nan, 106.83));
      expect(controller.currentPoint, isNull);

      // First sync fails; second sync immediately (without force) must NOT be blocked by cooldown
      await controller.setManualPoint(const LatLng(-6.365, 106.831));
      expect(postCalls, 1);
      expect(controller.hasUserMovedMap, isTrue);

      await controller.syncPresenceNow(force: false);
      expect(postCalls, 2);

      controller.stopPolling();
      controller.dispose();
    },
  );

  test(
    'Incident parses pipeline stage timestamps & confirms redup exit state',
    () {
      final incAck = Incident.fromMap({
        'id': 'inc-100',
        'title': 'SOS',
        'status': 'acknowledged',
        'latitude': -6.365,
        'longitude': 106.831,
        'stage_timestamps': {'acknowledged': '2026-11-13T10:00:00Z'},
      });
      expect(incAck.isPipelineConfirmedByBackend, isFalse);

      final incAccepted = Incident.fromMap({
        'id': 'inc-100',
        'title': 'SOS',
        'status': 'accepted',
        'latitude': -6.365,
        'longitude': 106.831,
        'stage_timestamps': {
          'acknowledged': '2026-11-13T10:00:00Z',
          'accepted': '2026-11-13T10:00:12Z',
        },
      });
      expect(incAccepted.isPipelineConfirmedByBackend, isTrue);
    },
  );

  testWidgets(
    'PipelineStatusPanel & HomeTicketMediaSection render without neon green glow or fake 0.65 jump',
    (tester) async {
      final incident = Incident(
        id: 'INC-10',
        title: 'Darurat Medis',
        description: 'Test',
        category: 'Medis',
        urgency: 'P1',
        status: 'accepted',
        latitude: -6.365,
        longitude: 106.831,
        createdAt: DateTime(2026, 11, 13, 15, 0),
        isVoiceNote: true,
        voiceDuration: '00:08',
        stageTimestamps: const {
          'acknowledged': '2026-11-13T08:00:00Z',
          'triaged': '2026-11-13T08:00:01Z',
          'broadcast': '2026-11-13T08:00:02Z',
          'accepted': '2026-11-13T08:00:10Z',
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  PipelineStatusPanel(incident: incident),
                  HomeTicketMediaSection(incident: incident),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Terkirim'), findsOneWidget);
      expect(find.text('Triase'), findsOneWidget);
      expect(find.text('Disiarkan'), findsOneWidget);
      expect(find.text('Relawan'), findsOneWidget);
      expect(find.text('Selesai'), findsOneWidget);

      final containers = tester.widgetList<Container>(find.byType(Container));
      for (final c in containers) {
        final dec = c.decoration;
        if (dec is BoxDecoration && dec.boxShadow != null) {
          for (final shadow in dec.boxShadow!) {
            expect(shadow.blurRadius, lessThanOrEqualTo(12));
            expect(shadow.spreadRadius, lessThanOrEqualTo(0));
          }
        }
      }

      // Tapping play without real voiceUrl/callback shows real honest snackbar instead of fake 0.65 bars
      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump();
      expect(
        find.text('Audio tercatat pada server dan menunggu unduhan media.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'SosCountdownOverlay uses crisp non-glow border instead of neon spread',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SosCountdownOverlay(countdownSeconds: 3, onAbort: () {}),
          ),
        ),
      );
      expect(find.text('MENGIRIM SINYAL DARURAT P1'), findsOneWidget);
      expect(find.text('BATALKAN SOS'), findsOneWidget);

      final containers = tester.widgetList<Container>(find.byType(Container));
      for (final c in containers) {
        final dec = c.decoration;
        if (dec is BoxDecoration && dec.boxShadow != null) {
          for (final shadow in dec.boxShadow!) {
            expect(shadow.blurRadius, lessThanOrEqualTo(12));
          }
        }
      }
    },
  );
}
