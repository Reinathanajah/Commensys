import 'dart:async';
import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts_screen.dart';
import 'package:commencys/screens/auth/auth_scaffold_shell.dart';
import 'package:commencys/screens/settings/settings_session_card.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/app_config.dart';
import 'package:commencys/services/audio/audio_playback_backend.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/config/app_config_store.dart';
import 'package:commencys/services/audio/incident_audio_player_service.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/settings/backend_connection_card.dart';
import 'package:commencys/widgets/sos/home/home_ticket_media_section.dart';
import 'package:commencys/widgets/sos/overlays/sos_fullscreen_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';

class _MemConfigStore implements AppConfigStorage {
  String? _url;
  @override
  Future<void> deleteBaseUrl() async => _url = null;
  @override
  Future<String?> readBaseUrl() async => _url;
  @override
  Future<void> writeBaseUrl(String value) async => _url = value;
}

class _IdleAudioBackend implements AudioPlaybackBackend {
  final played = <String>[];
  @override
  Stream<Duration> get onPositionChanged => const Stream.empty();
  @override
  Stream<Duration> get onDurationChanged => const Stream.empty();
  @override
  Stream<void> get onComplete => const Stream.empty();
  @override
  Stream<String> get onError => const Stream.empty();
  @override
  Future<void> play(String url, {String? authorizationHeader}) async =>
      played.add(url);
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets(
    'INT02-ALERTS-01: AlertsScreen renders incidents and dispatches volunteer accept/resolve',
    (tester) async {
      var status = 'broadcast';
      final api = ApiClient(
        baseUrl: 'http://commencys.test',
        client: MockClient((req) async {
          if (req.url.path == '/api/incidents') {
            return http.Response(
              jsonEncode([
                {
                  'id': 'inc-42',
                  'title': 'Evakuasi Warga',
                  'description': 'Butuh tandu',
                  'category': 'medical',
                  'urgency': 'P1',
                  'status': status,
                  'reporter_ref': 'usr_rep_owner',
                  'latitude': -6.2,
                  'longitude': 106.8,
                  'location_source': 'gps',
                  'created_at': '2026-11-14T12:00:00Z',
                },
              ]),
              200,
            );
          }
          if (req.url.path == '/api/incidents/inc-42/accept') {
            status = 'accepted';
            return http.Response(
              jsonEncode({'id': 'inc-42', 'status': 'accepted'}),
              200,
            );
          }
          if (req.url.path == '/api/incidents/inc-42/resolve') {
            status = 'resolved';
            return http.Response(
              jsonEncode({'id': 'inc-42', 'status': 'resolved'}),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      auth.sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'jwt-vol',
        'user': {
          'id': 'usr_vol_ahmad',
          'username': 'vol-ahmad',
          'display_name': 'Ahmad',
          'role': 'volunteer',
          'email': 'ahmad@commensys.local',
          'phone': '0812',
        },
      });
      final socket = CoordinationSocket(
        channelFactory: (_) => FakeWebSocketChannel(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AlertsScreen(api: api, socket: socket, authSession: auth),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Evakuasi Warga'), findsOneWidget);
      expect(find.text('Broadcasting'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-42')));
      await tester.pumpAndSettle();
      final openTake = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_take_btn')));
      expect(openTake.onPressed, isNotNull);
      await tester.tap(find.byKey(const Key('home_ticket_detail_take_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Offered'), findsOneWidget);

      await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-42')));
      await tester.pumpAndSettle();
      final dimmedTake = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_take_btn')));
      expect(dimmedTake.onPressed, isNull);
      expect(find.byKey(const Key('home_ticket_detail_resolve_btn')), findsNothing);
      await tester.tap(find.byKey(const Key('home_ticket_detail_close_btn')));
      await tester.pumpAndSettle();

      // Switch to ticket creator -> dimmed Batalkan + active Selesai beside it
      auth.sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'jwt-rep',
        'user': {
          'id': 'usr_rep_owner',
          'username': 'wahibjosh',
          'display_name': 'Wahib',
          'role': 'reporter',
        },
      });
      await tester.pump();
      await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-42')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_cancel_btn'))).onPressed, isNull);
      await tester.tap(find.byKey(const Key('home_ticket_detail_resolve_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Finished'), findsOneWidget);

      socket.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'INT02-RECEIPT-01 & INT02-CFG-01: HomeTicketMediaSection plays voiceUrl and Settings persists baseUrl',
    (tester) async {
      AppConfig.configureStorage(_MemConfigStore());
      final backend = _IdleAudioBackend();
      final player = IncidentAudioPlayerService(backend: backend);
      final inc = Incident(
        id: 'inc-voice-1',
        title: 'SOS',
        description: 'Tolong',
        category: 'sos',
        urgency: 'P1',
        status: 'acknowledged',
        latitude: -6.2,
        longitude: 106.8,
        createdAt: DateTime(2026, 11, 14, 12, 0),
        isVoiceNote: true,
        voiceUrl: '/api/media/voice-1.wav',
        voiceDuration: '00:08',
      );
      final api = ApiClient(
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({'status': 'ok', 'mode': 'sqlite'}),
            200,
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                HomeTicketMediaSection(incident: inc, audioPlayer: player),
                BackendConnectionCard(api: api),
              ],
            ),
          ),
        ),
      );
      expect(find.text('00:08'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pumpAndSettle();
      expect(backend.played.single, contains('/api/media/voice-1.wav'));

      await tester.enterText(
        find.byType(TextField),
        'http://192.168.1.99:8000/',
      );
      await tester.drag(find.byType(ListView), const Offset(0, -240));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simpan & Uji Koneksi'));
      await tester.pumpAndSettle();
      expect(AppConfig.baseUrl, 'http://192.168.1.99:8000');
      expect(find.textContaining('Terhubung'), findsOneWidget);

      // Quick preset chip sets Android emulator URL (INT-02 1.6)
      await tester.tap(find.text('Emulator Android (10.0.2.2)'));
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, 'http://10.0.2.2:8000');

      await AppConfig.resetBaseUrl();
      player.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'INT02-ALERTS-02: Reporter AlertsScreen shows metadata, opens detail sheet, & cancels incident',
    (tester) async {
      var status = 'broadcast';
      final api = ApiClient(
        baseUrl: 'http://commencys.test',
        client: MockClient((req) async {
          if (req.url.path == '/api/incidents') {
            return http.Response(
              jsonEncode([
                {
                  'id': 'inc-rep-1',
                  'title': 'Tiang Miring',
                  'description': 'Hampir tumbang',
                  'category': 'facility',
                  'urgency': 'P3',
                  'status': status,
                  'reporter_ref': 'usr_rep_1',
                  'latitude': -6.36,
                  'longitude': 106.83,
                  'location_source': 'gps',
                  'accuracy_m': 14.0,
                  'created_at': '2026-11-14T12:00:00Z',
                },
              ]),
              200,
            );
          }
          if (req.url.path == '/api/incidents/inc-rep-1/cancel') {
            status = 'cancelled';
            return http.Response(
              jsonEncode({'id': 'inc-rep-1', 'status': 'cancelled'}),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = AuthSession.fromApiPayload({
          'access_token': 'jwt-rep',
          'user': {
            'id': 'usr_rep_1',
            'username': 'wahibjosh',
            'display_name': 'Josh',
            'role': 'reporter',
          },
        });
      final socket = CoordinationSocket(
        channelFactory: (_) => FakeWebSocketChannel(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AlertsScreen(api: api, socket: socket, authSession: auth),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('alerts_filter_pill_accepted')), findsOneWidget);
      expect(find.byKey(const Key('alerts_lapis_legit_legend')), findsOneWidget);
      expect(find.text('Fasilitas'), findsOneWidget);
      expect(find.text('Tiang Miring'), findsOneWidget);

      await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-rep-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_ticket_detail_resolve_btn')), findsOneWidget);
      expect(find.byKey(const Key('home_ticket_detail_cancel_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('home_ticket_detail_cancel_btn')));
      await tester.pumpAndSettle();
      expect(status, 'cancelled');
      expect(find.text('Tiang Miring'), findsNothing);
      expect(find.text('Belum ada laporan aktif saat ini.'), findsOneWidget);

      socket.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'SettingsSessionCard renders account summary without legacy widget pairing UI & chrome stays clean',
    (tester) async {
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async => http.Response('{}', 200)),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = AuthSession.fromApiPayload({
          'access_token': 'jwt-vol-1',
          'user': {
            'id': 'usr_vol_ahmad',
            'username': 'vol-ahmad',
            'display_name': 'Ahmad Relawan',
            'role': 'volunteer',
          },
        });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSessionCard(authSession: auth),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ahmad Relawan'), findsOneWidget);
      expect(find.text('@vol-ahmad (volunteer)'), findsOneWidget);
      expect(find.text('Keluar'), findsOneWidget);
      expect(find.text('Hubungkan Widget'), findsNothing);
      expect(find.text('Salin Link :8081'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const AuthScaffoldShell(
                  backgroundAsset: 'assets/images/Background_Account.jpg',
                  slideAnimation: AlwaysStoppedAnimation(Offset.zero),
                  fadeAnimation: AlwaysStoppedAnimation(1.0),
                  child: Text('Form Masuk'),
                ),
                SosFullscreenOverlay(
                  activeOverlay: 'settings',
                  isSoundOn: true,
                  onSoundToggled: (_) {},
                  onClose: () {},
                  authSession: auth,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('09:41'), findsNothing);
      expect(find.text('5G'), findsNothing);
      expect(find.byIcon(Icons.battery_full), findsNothing);
      expect(find.byIcon(Icons.signal_cellular_4_bar), findsNothing);
      expect(find.text('Widget Siaga Relawan'), findsNothing);
      expect(find.byKey(const Key('settings_widget_switch')), findsNothing);

      auth.dispose();
      api.dispose();
    },
  );
}
