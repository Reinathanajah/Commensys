import 'dart:convert';
import 'dart:typed_data';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/screens/map_screen.dart';
import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_buffer_dialog.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/media_capture_service.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/widgets/sos/sos_form_drawer.dart';
import 'package:commencys/widgets/sos/sos_button.dart';
import 'package:commencys/widgets/voice/voice_report_dialog.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:record/record.dart';

class _StubLocationService extends LocationService {
  LocationPermission perm = LocationPermission.whileInUse;
  bool enabled = true;
  LatLng coords = const LatLng(-6.3641, 106.8321);

  @override
  Future<LocationPermission> permissionStatus() async => perm;

  @override
  Future<bool> serviceEnabled() async => enabled;

  @override
  Future<LocationAccess> ensurePermission() async => LocationAccess.ready;

  @override
  Future<Position> currentPosition() async => Position(
    latitude: coords.latitude,
    longitude: coords.longitude,
    timestamp: DateTime(2026),
    accuracy: 7.5,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

class _StubAudioRecorder implements AudioRecorder {
  bool granted = true;
  bool recording = false;
  bool paused = false;
  double currentDb = -18.0;
  bool stopped = false;

  @override
  Future<bool> hasPermission({bool request = true}) async => granted;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    recording = true;
    paused = false;
  }

  @override
  Future<void> pause() async {
    paused = true;
    recording = false;
  }

  @override
  Future<void> resume() async {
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
    stopped = true;
    recording = false;
    paused = false;
    return null;
  }

  @override
  Future<void> cancel() async => stop();

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Uint8List _samplePngBytes() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  testWidgets(
    'INT01-AUTH-01 & 02: Sign in uses backend API with hardcoded creds and surfaces errors on 401',
    (tester) async {
      final api = ApiClient(
        baseUrl: 'http://commencys.test',
        client: MockClient((request) async {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          if (payload['password'] == 'joshwahib') {
            return http.Response(
              jsonEncode({
                'access_token': 'jwt.valid.token',
                'token_type': 'bearer',
                'user': {
                  'id': 'usr_wahibjosh',
                  'username': 'wahibjosh',
                  'display_name': 'Wahib Josh',
                  'role': 'reporter',
                  'phone': '+628117998790',
                  'email': 'wahibjosh@gmail.com',
                  'verified': true,
                },
              }),
              200,
            );
          }
          return http.Response('{"detail":"Invalid credentials"}', 401);
        }),
      );
      final authService = AuthSessionService(api: api, inMemoryOnly: true);
      var authedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: AuthScreen(
            authSession: authService,
            initialStep: AuthStep.signIn,
            quickFillPresets: const [
              TestAccountPreset(
                label: 'Pelapor (wahibjosh)',
                username: 'wahibjosh',
                password: 'joshwahib',
                phone: '+628117998790',
                email: 'wahibjosh@gmail.com',
                role: 'reporter',
              ),
            ],
            onAuthenticated: () => authedCount += 1,
          ),
        ),
      );

      // Wrong password -> 401 stays on AuthScreen with error message
      final textFields = find.byType(TextField);
      await tester.enterText(textFields.at(0), 'wahibjosh');
      await tester.enterText(textFields.at(1), 'wrongpass123');
      await tester.tap(find.text('Sign in').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(authedCount, 0);
      expect(find.textContaining('Login gagal'), findsOneWidget);

      // Preset chips removed from Sign In; submit valid credentials directly for 200
      expect(find.text('Pelapor (wahibjosh)'), findsNothing);
      await tester.enterText(textFields.at(1), 'joshwahib');
      await tester.pump();
      await tester.tap(find.text('Sign in').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(authedCount, 1);
      expect(authService.currentSession?.username, 'wahibjosh');
      expect(
        authService.currentSession?.authorizationHeader,
        'Bearer jwt.valid.token',
      );

      authService.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'INT01-SOS-01 & INT01-COH-01: Coherence updates manual pin across Map, Report Form, and SOS dispatch',
    (tester) async {
      final recordedRequests = <Map<String, dynamic>>[];
      final recordedAuth = <String?>[];
      final recordedPaths = <String>[];

      final api = ApiClient(
        baseUrl: 'http://commencys.test',
        client: MockClient((request) async {
          recordedPaths.add(request.url.path);
          recordedAuth.add(
            request.headers['authorization'] ??
                request.headers['Authorization'],
          );
          if (request.url.path == '/api/auth/login') {
            return http.Response(
              jsonEncode({
                'access_token': 'jwt.coh.token',
                'user': {
                  'id': 'usr_vol_ahmad',
                  'username': 'vol-ahmad',
                  'display_name': 'Ahmad (Relawan)',
                  'role': 'volunteer',
                  'verified': true,
                },
              }),
              200,
            );
          }
          if (request.url.path == '/api/presence/location') {
            return http.Response(
              jsonEncode({
                'user_id': 'usr_vol_ahmad',
                'username': 'vol-ahmad',
                'display_name': 'Ahmad (Relawan)',
                'role': 'volunteer',
                'latitude': -6.3702,
                'longitude': 106.8288,
                'is_online': true,
                'is_self': true,
                'location_precision': 'exact',
              }),
              200,
            );
          }
          if (request.url.path == '/api/presence/users') {
            return http.Response(
              jsonEncode([
                {
                  'user_id': 'usr_vol_ahmad',
                  'username': 'vol-ahmad',
                  'display_name': 'Ahmad (Relawan)',
                  'role': 'volunteer',
                  'latitude': -6.3702,
                  'longitude': 106.8288,
                  'is_online': true,
                  'is_self': true,
                  'location_precision': 'exact',
                },
                {
                  'user_id': 'usr_wahibjosh',
                  'username': 'wahibjosh',
                  'display_name': 'Wahib Josh',
                  'role': 'reporter',
                  'latitude': -6.365,
                  'longitude': 106.831,
                  'is_online': true,
                  'is_self': false,
                  'location_precision': 'exact',
                },
              ]),
              200,
            );
          }
          final decoded = jsonDecode(request.body) as Map<String, dynamic>;
          recordedRequests.add(decoded);
          return http.Response(
            jsonEncode({
              'id': 'ticket-${recordedRequests.length}',
              'title': decoded['title'] ?? 'SOS',
              'description': decoded['description'] ?? '',
              'category': decoded['category'] ?? 'sos',
              'urgency': 'P1',
              'status': 'acknowledged',
              'latitude': decoded['latitude'],
              'longitude': decoded['longitude'],
              'location_source': decoded['location_source'],
              'reporter_name': decoded['reporter_name'],
              'reporter_ref': 'usr_vol_ahmad',
            }),
            201,
          );
        }),
      );

      final authService = AuthSessionService(api: api, inMemoryOnly: true);
      await authService.signIn(
        username: 'vol-ahmad',
        password: 'ahmadrelawan2026',
      );

      final locationService = _StubLocationService();
      final liveLocation = LiveLocationController(
        locationService: locationService,
        api: api,
        authSession: authService,
        enablePositionStream: false,
      );
      final coherence = ReporterCoherenceController(
        api: api,
        authSession: authService,
        liveLocation: liveLocation,
      );

      // Update location via manual pin -> syncs /api/presence/location & shares point across all modules
      await liveLocation.setManualPoint(const LatLng(-6.3702, 106.8288));
      await liveLocation.refreshActiveUsers();

      // Dispatch SOS through coherence controller -> must use vol-ahmad + new manual coords + Bearer JWT
      final sosIncident = await coherence.dispatchSos(
        idempotencyKey: 'coh-sos-1',
        category: 'Kebakaran',
        description: 'Asap tebal di pos selatan',
      );
      expect(sosIncident.reporterName, 'Ahmad (Relawan)');
      expect(sosIncident.latitude, -6.3702);
      expect(sosIncident.longitude, 106.8288);
      expect(recordedRequests.last['location_source'], 'manual');
      expect(recordedAuth.last, 'Bearer jwt.coh.token');
      expect(coherence.recentIncidents.length, 1);

      // INT01-MAP-01: Render MapScreen and check own pin + peer user pin + incident marker
      await tester.pumpWidget(
        MaterialApp(
          home: MapScreen(
            location: locationService,
            liveLocation: liveLocation,
            coherence: coherence,
          ),
        ),
      );
      await tester.pump();
      expect(recordedPaths, contains('/api/sos'));
      expect(find.bySemanticsLabel('Pin User Anda: vol-ahmad'), findsOneWidget);
      expect(find.bySemanticsLabel('Pin User: wahibjosh'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Insiden ${sosIncident.title}'),
        findsOneWidget,
      );

      // Resolve first active incident before tapping SOS again (Rule C)
      coherence.applyPipelineEvent({
        'id': sosIncident.id,
        'status': 'resolved',
      });

      // Also render SosScreen wired to liveLocation & coherence -> redundant SosButton is omitted; InformEventBox SOS mode dispatches with same user & coords
      await tester.pumpWidget(
        MaterialApp(
          home: SosScreen(
            api: api,
            authSession: authService,
            liveLocation: liveLocation,
            coherence: coherence,
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(SosButton), findsNothing);
      await tester.tap(find.byKey(const Key('home_inform_event_box')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const Key('inform_cat_Kebakaran')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('inform_mode_sos_btn')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(find.byKey(const Key('inform_event_desc_input')), 'Darurat SOS');
      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(coherence.recentIncidents.length, 2);

      coherence.dispose();
      liveLocation.dispose();
      authService.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'INT01-FORM-01 & INT01-FORM-02: Real photo capture & retake on SosFormDrawer and InformEventBufferDialog form submission',
    (tester) async {
      final pngBytes = _samplePngBytes();
      var pickCount = 0;
      final mediaService = MediaCaptureService(
        picker: (source) async {
          pickCount += 1;
          return XFile.fromData(
            pngBytes,
            name: 'capture_$pickCount.png',
            path: '/tmp/capture_$pickCount.png',
            mimeType: 'image/png',
          );
        },
      );

      // 1. SosFormDrawer "Ambil Ulang" uses MediaCaptureService (no hardcoded asset)
      CapturedPhoto? capturedInDrawer;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: SosFormDrawer(
                  titleController: TextEditingController(text: 'Pohon Tumbang'),
                  narrativeController: TextEditingController(
                    text: 'Menutup jalan',
                  ),
                  selectedCategory: 'Fasilitas',
                  photoPath: capturedInDrawer?.path,
                  photoData: capturedInDrawer?.base64Data,
                  mediaService: mediaService,
                  onCategoryChanged: (_) {},
                  onPhotoPicked: (_) {},
                  onCapturedPhoto: (p) => setState(() => capturedInDrawer = p),
                  onPhotoRemoved: () => setState(() => capturedInDrawer = null),
                  onVoiceReportTap: () {},
                  onSubmit: () {},
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('Kamera'));
      await tester.pumpAndSettle();
      expect(find.text('Pilih Gambar'), findsNothing);
      await tester.tap(find.byKey(const Key('photo_source_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Sesuaikan Foto'), findsNothing);
      expect(pickCount, 1);
      expect(capturedInDrawer?.mimeType, 'image/png');
      expect(MediaCaptureService.detectImageMimeType(capturedInDrawer!.bytes), 'image/png');

      await tester.tap(find.text('Ambil Ulang'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('photo_source_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Sesuaikan Foto'), findsNothing);
      expect(pickCount, 2);
      expect(capturedInDrawer?.path, '/tmp/capture_2.png');

      // 2. Standalone InformEventBufferDialog enabled submit with real photo + GPS point
      Map<String, dynamic>? postedBody;
      final api = ApiClient(
        baseUrl: 'http://commencys.test',
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (request.url.path == '/api/incidents') postedBody = body;
          return http.Response(jsonEncode({'id': 'rep-1', ...body}), 201);
        }),
      );
      final liveAuth = AuthSessionService(api: api, inMemoryOnly: true);
      final liveLoc = LiveLocationController(
        locationService: _StubLocationService(),
        api: api,
        authSession: liveAuth,
        enablePositionStream: false,
      );
      Incident? submittedIncident;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  submittedIncident = await openInformEventBufferDialog(
                    ctx,
                    api: api,
                    liveLocation: liveLoc,
                    mediaService: mediaService,
                  );
                },
                child: const Text('Buka Form Event'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buka Form Event'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('inform_cat_Fasilitas')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('inform_event_title_input')), 'Kebocoran Gas');
      await tester.enterText(
        find.byKey(const Key('inform_event_desc_input')),
        'Bau gas menyengat di lobi',
      );
      await tester.tap(find.byKey(const Key('inform_loc_gps_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('inform_photo_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Pilih Gambar'), findsNothing);
      await tester.tap(find.byKey(const Key('photo_source_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Sesuaikan Foto'), findsNothing);
      expect(find.byKey(const Key('inform_photo_preview_box')), findsOneWidget);

      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pumpAndSettle();

      expect(submittedIncident?.id, 'rep-1');
      expect(postedBody?['photo_mime_type'], 'image/png');
      expect(MediaCaptureService.detectImageMimeType(base64Decode(postedBody?['photo_data'] as String)), 'image/png');
      liveLoc.dispose();
      liveAuth.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'INT01-VOICE-01: VoiceReportDialog shows honest permission state and cleans up on cancel',
    (tester) async {
      final deniedRecorder = _StubAudioRecorder()..granted = false;
      var canceled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoiceReportDialog(
              recorder: deniedRecorder,
              onSubmittedWithAudioMime: (_, __, ___) {},
              onCanceled: () => canceled = true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Izin mikrofon diperlukan'), findsOneWidget);
      expect(find.text('Coba Izin Mikrofon Lagi'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete));
      await tester.pump();
      expect(canceled, isTrue);
    },
  );
}
