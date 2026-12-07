import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:commencys/models/assignment_offer.dart';
import 'package:commencys/models/directory_member.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map/map_location_helper.dart';
import 'package:commencys/screens/sos/sos_controller_helpers.dart';
import 'package:commencys/screens/sos/sos_screen_controller.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/audio/audio_playback_interface.dart';
import 'package:commencys/services/audio/incident_audio_player_service.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/event_notification_dispatcher.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location/live_location_state.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/directory/directory_member_badges.dart';
import 'package:commencys/widgets/profile/profile_app_toggles.dart';
import 'package:commencys/widgets/sos/account_modal/sos_account_calendar.dart';
import 'package:commencys/widgets/sos/account_modal/sos_account_stats.dart';
import 'package:commencys/widgets/sos/sos_account_modal.dart';
import 'package:commencys/widgets/sos/sos_button.dart';
import 'package:commencys/widgets/sos/sos_settings_modal.dart';

class _StubNotifSocket extends CoordinationSocket {
  final Stream<Map<String, dynamic>> _stream;
  _StubNotifSocket(this._stream);
  @override
  Stream<Map<String, dynamic>> get messages => _stream;
}

class _NoopAudioBackend implements AudioPlaybackBackend {
  @override
  Stream<Duration> get onPositionChanged => const Stream.empty();
  @override
  Stream<Duration> get onDurationChanged => const Stream.empty();
  @override
  Stream<void> get onComplete => const Stream.empty();
  @override
  Stream<String> get onError => const Stream.empty();
  @override
  Future<void> play(String url, {String? authorizationHeader}) async {}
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
  testWidgets('SosButton settles idle without infinite repeat loop', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SosButton(onTrigger: () {})))));
    await tester.pumpAndSettle();
    expect(find.byType(SosButton), findsOneWidget);
  });

  testWidgets('ProfileAppToggles uses Notification switch, syncs pref, & dispatches targeted WS events when ON', (tester) async {
    var notifVal = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileAppToggles(
            isNotificationOn: notifVal,
            onNotificationToggled: (v) => notifVal = v,
          ),
        ),
      ),
    );
    expect(find.text('Home Widget'), findsNothing);
    expect(find.text('Notification'), findsOneWidget);
    await tester.tap(find.byKey(const Key('toggle_app_notification')));
    expect(notifVal, isFalse);

    final session = AuthSession.fromApiPayload({
      'access_token': 'tok',
      'user': {'id': 'usr_me', 'username': 'me', 'display_name': 'Me', 'role': 'volunteer'},
    });
    expect(isEventTargetedToUser({'type': 'incident.offered', 'offered_to': 'usr_me', 'title': 'Kebakaran'}, session), isTrue);
    expect(isEventTargetedToUser({'type': 'incident.created', 'reporter_ref': 'usr_me', 'title': 'Milik Sendiri'}, session), isFalse);
    expect(isEventTargetedToUser({
      'type': 'incident.broadcast',
      'reporter_ref': 'usr_me',
      'recommended': true,
      'notification_title': 'Direkomendasikan untuk Relawan Umum: Monyet Tumbang',
    }, session), isFalse);
    expect(isEventTargetedToUser({
      'type': 'incident.broadcast',
      'recommended': true,
      'notification_title': 'Direkomendasikan untuk Relawan Umum: Monyet Tumbang',
    }, session, isOwnIncident: true), isFalse);
    expect(isEventTargetedToUser({
      'type': 'incident.accepted',
      'reporter_ref': 'usr_me',
      'accepted_by': 'usr_other_vol',
      'title': 'Monyet Tumbang',
    }, session), isTrue);
    expect(isEventTargetedToUser({
      'type': 'incident.accepted',
      'reporter_ref': 'usr_me',
      'accepted_by': 'usr_me',
      'title': 'Monyet Tumbang',
    }, session), isFalse);
    expect(isEventTargetedToUser({'type': 'incident.broadcast', 'recommended': true, 'title': 'Direkomendasikan'}, session), isTrue);
  });

  test('IncidentAudioPlayerService & Notification SharedPreferences persist cleanly', () async {
    SharedPreferences.setMockInitialValues({});
    final audio = IncidentAudioPlayerService(backend: _NoopAudioBackend());
    await audio.setSoundEnabled(false);
    await saveSosDevicePref(sosPrefNotificationKey, false);
    final prefs = await SharedPreferences.getInstance();
    expect(audio.isSoundEnabled, isFalse);
    expect(AppNotificationPreferences.enabled.value, isFalse);
    expect(prefs.getBool(sosPrefNotificationKey), isFalse);
    await saveSosDevicePref(sosPrefNotificationKey, true);
    expect(AppNotificationPreferences.enabled.value, isTrue);
    audio.dispose();
  });

  testWidgets('AppEventNotificationListener fires SnackBar ONLY on cancel/resolve with white bell, formatted words, & Lihat only for resolve', (tester) async {
    final ctrl = StreamController<Map<String, dynamic>>.broadcast();
    addTearDown(ctrl.close);
    AppNotificationPreferences.enabled.value = true;
    final listener = AppEventNotificationListener();
    addTearDown(listener.dispose);
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((_) async => http.Response('{}', 200)));
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(auth.dispose);
    auth.sessionNotifier.value = AuthSession.fromApiPayload({
      'access_token': 'jwt',
      'user': {'id': 'u_target', 'username': 'target_user', 'display_name': 'Target', 'role': 'reporter'},
    });
    InAppEventBannerPayload? tappedPayload;

    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (ctx) {
        listener.attach(
          socket: _StubNotifSocket(ctrl.stream),
          authSession: auth,
          onNotify: (p) => listener.showBanner(ctx, p, onViewResolved: (target) => tappedPayload = target),
        );
        return const Scaffold(body: SizedBox.shrink());
      }),
    ));

    // Non-terminal events must NOT emit the in-app bell banner
    ctrl.add({'type': 'incident.offered', 'id': 'inc-n0', 'offered_to': 'u_target', 'title': 'Darurat Abai'});
    ctrl.add({'type': 'incident.accepted', 'id': 'inc-n0b', 'reporter_ref': 'u_target', 'accepted_by': 'vol1', 'title': 'Relawan Jalan'});
    ctrl.add({'type': 'incident.cancelled', 'id': 'inc-adm', 'reporter_ref': 'u_target', 'purged_by_admin': true, 'title': 'Dihapus Admin'});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app_event_notification_snackbar')), findsNothing);

    // Cancel event -> white-filled bell, bold red dibatalkan, zero Lihat button
    ctrl.add({'type': 'incident.cancelled', 'id': 'inc-c1', 'reporter_ref': 'u_target', 'title': 'Lampu PJU Mati'});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app_event_notification_snackbar')), findsOneWidget);
    final cancelBell = tester.widget<Icon>(find.byKey(const Key('app_event_notification_bell')));
    expect(cancelBell.icon, Icons.notifications_rounded);
    expect(cancelBell.color, Colors.white);
    final cancelTextWidget = tester.widget<Text>(find.byKey(const Key('app_event_notification_text')));
    final cancelSpanTree = cancelTextWidget.textSpan! as TextSpan;
    expect(cancelSpanTree.toPlainText(), 'Event Lampu PJU Mati telah berhasil dibatalkan');
    final cancelSpan = cancelSpanTree.children!.whereType<TextSpan>().last;
    expect(cancelSpan.text, 'dibatalkan');
    expect(cancelSpan.style?.fontWeight, FontWeight.w800);
    expect(cancelSpan.style?.color, const Color(0xFFF87171));
    expect(find.byKey(const Key('app_event_notification_lihat_btn')), findsNothing);

    // Resolve event -> white-filled bell, bold bright green (no glow) selesai, with Lihat button
    ctrl.add({'type': 'incident.resolved', 'id': 'inc-r1', 'reporter_ref': 'u_target', 'title': 'Darurat Klinik'});
    await tester.pumpAndSettle();
    final resolveTextWidget = tester.widget<Text>(find.byKey(const Key('app_event_notification_text')));
    final resolveSpanTree = resolveTextWidget.textSpan! as TextSpan;
    expect(resolveSpanTree.toPlainText(), 'Event Darurat Klinik telah selesai');
    final resolveSpan = resolveSpanTree.children!.whereType<TextSpan>().last;
    expect(resolveSpan.text, 'selesai');
    expect(resolveSpan.style?.fontWeight, FontWeight.w800);
    expect(resolveSpan.style?.color, const Color(0xFF4ADE80));
    expect(resolveSpan.style?.shadows, isNull);
    expect(find.byKey(const Key('app_event_notification_lihat_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('app_event_notification_lihat_btn')));
    await tester.pumpAndSettle();
    expect(tappedPayload?.incidentId, 'inc-r1');

    // Notifications OFF suppresses terminal events too
    await saveSosDevicePref(sosPrefNotificationKey, false);
    ctrl.add({'type': 'incident.resolved', 'id': 'inc-r2', 'reporter_ref': 'u_target', 'title': 'Darurat Kedua'});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app_event_notification_snackbar')), findsNothing);
    await saveSosDevicePref(sosPrefNotificationKey, true);
  });

  testWidgets('SosSettingsModal header, close btn, token continuity & nullable avatarData', (tester) async {
    final patchBodies = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(jsonEncode({
            'access_token': 'tok-1',
            'user': {'id': 'u1', 'username': 'josh_reporter', 'display_name': 'Josh', 'role': 'reporter', 'phone': '+628117998790', 'verified': true, 'avatar_data': 'data:image/png;base64,AA=='},
          }), 200);
        }
        if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          patchBodies.add(b);
          return http.Response(jsonEncode({
            'user': {'id': 'u1', 'username': 'josh_reporter', 'display_name': b['display_name'] ?? 'Josh', 'role': 'reporter', 'phone': b['phone'] ?? '+628117998790', 'verified': true, 'avatar_data': b.containsKey('avatar_data') ? b['avatar_data'] : 'data:image/png;base64,AA=='},
          }), 200);
        }
        if (req.url.path == '/api/auth/change-password') {
          return http.Response(jsonEncode({'status': 'password_updated', 'access_token': 'tok-2', 'user': {'id': 'u1', 'username': 'josh_reporter', 'display_name': 'Josh', 'role': 'reporter', 'verified': true}}), 200);
        }
        return http.Response('{}', 404);
      }),
    );
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(auth.dispose);
    await auth.signIn(username: 'josh_reporter', password: 'pw');

    var backed = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: SosSettingsModal(isSoundOn: true, onSoundToggled: (_) {}, onBack: () => backed = true, authSession: auth, api: api),
    ))));

    expect(find.text('Edit Profile'), findsOneWidget);
    expect(find.text('Edit @josh_reporter Profile'), findsNothing);
    expect(find.text('Ubah Foto'), findsNothing);
    expect(find.text('ID +62 Wajib'), findsNothing);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    expect(find.text('Back'), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('edit_profile_save_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
    await tester.pumpAndSettle();
    expect(patchBodies.single.containsKey('avatar_data'), isFalse);

    await auth.changePassword(currentPassword: 'pw', newPassword: 'newpassword8');
    expect(auth.currentSession?.accessToken, 'tok-2');

    await tester.ensureVisible(find.byKey(const Key('edit_profile_close_btn')));
    await tester.tap(find.byKey(const Key('edit_profile_close_btn')));
    expect(backed, isTrue);
  });

  testWidgets('SosAccountModal omits calendar & stats while rendering Profesi, Minat & Joined date', (tester) async {
    final now = DateTime.now();
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((_) async => http.Response(jsonEncode({
        'access_token': 't',
        'user': {'id': 'u1', 'username': 'u_one', 'display_name': 'U One', 'role': 'volunteer', 'verified': true, 'created_at': '2026-04-15T10:00:00Z'},
        'survey': {'profession': 'Dokter', 'interest_text': 'Penanganan penyakit kaki dan luka', 'survey_completed': true},
      }), 200)),
    );
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(auth.dispose);
    await auth.signIn(username: 'u_one', password: 'pw');
    final incidents = [
      Incident(id: 'i1', title: 'Lapor Uji', description: 'd', category: 'medis', urgency: 'high', status: 'open', latitude: -6.3, longitude: 106.8, createdAt: DateTime(now.year, now.month, 10), reporterRef: 'u1'),
      Incident(id: 'i2', title: 'Respon Multi', description: 'd', category: 'medis', urgency: 'high', status: 'accepted', latitude: -6.3, longitude: 106.8, createdAt: DateTime(now.year, now.month, 12), acceptedVolunteers: ['u_other', 'u1']),
    ];
    await tester.pumpWidget(MaterialApp(home: Scaffold(backgroundColor: const Color(0xFF0A1938), body: SingleChildScrollView(child: SosAccountModal(onBack: () {}, authSession: auth, incidents: incidents)))));
    expect(find.text('15 April 2026'), findsOneWidget);
    expect(find.text('Profesi'), findsOneWidget);
    expect(find.text('Dokter'), findsOneWidget);
    expect(find.text('Minat'), findsOneWidget);
    expect(find.text('Show Calendars'), findsNothing);
    expect(find.text('Report'), findsNothing);
    expect(find.text('Respond'), findsNothing);

    // Preserve SosAccountStats & SosAccountCalendarBox module checks for upcoming HomePage.
    final stats = SosAccountStats.compute(auth.currentSession, incidents);
    expect(stats.reportCount, 1);
    expect(stats.respondCount, 1);
    var selectedDate = '';
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SosAccountCalendarBox(
      calendarYear: now.year,
      calendarMonth: now.month - 1,
      selectedDateKey: null,
      activityByDate: stats.activityByDate,
      onMonthChanged: (_, __) {},
      onDateSelected: (_, detail) => selectedDate = detail,
    )))));
    await tester.ensureVisible(find.text('10'));
    await tester.tap(find.text('10'));
    await tester.pump();
    expect(selectedDate, contains('Lapor Uji'));
  });

  testWidgets('DirectoryMemberContactChips copies WA/IG links & LiveLocationState resets stale name', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    const m = DirectoryMember(id: '1', username: 'budi', displayName: 'Budi', role: 'volunteer', isOnline: true, phone: '08123456789', instagram: 'budi.ui');
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DirectoryMemberContactChips(member: m))));
    await tester.tap(find.text('WA: 08123456789'));
    expect(copied, 'https://wa.me/628123456789');

    final loc = LiveLocationState()..applyManual(const LatLng(-6.36, 106.82), locationName: 'Posko Manual');
    loc.applyGps(Position(latitude: -6.37, longitude: 106.83, timestamp: DateTime.now(), accuracy: 5, altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speed: 0, speedAccuracy: 0));
    expect(loc.locationName, isNull);
  });

  test('WS incident.purged synchronously clears coherence, SOS active/fallback/offers, and MapScreen seen IDs', () async {
    SharedPreferences.setMockInitialValues({});
    final ctrl = StreamController<Map<String, dynamic>>.broadcast();
    addTearDown(ctrl.close);
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((_) async => http.Response('{}', 200)));
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    addTearDown(auth.dispose);
    final liveLoc = LiveLocationController(locationService: LocationService(), api: api, authSession: auth, enablePositionStream: false);
    addTearDown(liveLoc.dispose);
    final socket = _StubNotifSocket(ctrl.stream);
    final coherence = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc, socket: socket);
    addTearDown(coherence.dispose);
    final sosCtrl = SosScreenController(api: api, socket: socket, authSession: auth, liveLocation: liveLoc, coherence: coherence);
    addTearDown(sosCtrl.dispose);

    final inc = Incident(id: 'inc-purge-ws', title: 'Kabel Putus', description: 'Bahaya', category: 'facility', urgency: 'P2', status: 'broadcast', latitude: -6.36, longitude: 106.82, createdAt: DateTime.now().toUtc(), reporterRef: 'u1');
    coherence.recordLocalIncident(inc);
    sosCtrl.trackIncident(inc);
    sosCtrl.homeFallbackIncidents = [inc];
    sosCtrl.homeOffers = [AssignmentOffer(id: 'off-1', incidentId: 'inc-purge-ws', volunteerRef: 'vol-1', offeredAt: DateTime.now().toUtc(), incident: inc)];

    final seenMapIds = <String>{};
    expect(syncRemovedCoherenceIds(seenMapIds, coherence.recentIncidents), isEmpty);
    expect(seenMapIds, {'inc-purge-ws'});

    ctrl.add({'type': 'incident.purged', 'id': 'inc-purge-ws', 'purged_by_admin': true, 'status': 'cancelled'});
    await Future<void>.delayed(Duration.zero);

    expect(coherence.recentIncidents, isEmpty);
    expect(sosCtrl.activeIncident, isNull);
    expect(sosCtrl.homeFallbackIncidents, isEmpty);
    expect(sosCtrl.homeOffers, isEmpty);
    expect(syncRemovedCoherenceIds(seenMapIds, coherence.recentIncidents), {'inc-purge-ws'});
    expect(seenMapIds, isEmpty);
  });
}
