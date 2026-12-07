import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/notifications/home_widget_platform_bridge.dart';
import 'package:commencys/services/notifications/widget_notification_controller.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';

class _FakeSocket extends CoordinationSocket {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  final ValueNotifier<bool> _conn = ValueNotifier<bool>(true);

  @override
  Stream<Map<String, dynamic>> get messages => _ctrl.stream;

  @override
  ValueListenable<bool> get connectionState => _conn;

  @override
  bool get isConnected => _conn.value;

  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);

  @override
  void dispose() {
    _conn.dispose();
    _ctrl.close();
  }
}

void main() {
  test('Live account.deleted WS frame immediately clears active user session while ignoring other users', () async {
    final api = ApiClient(
      baseUrl: 'http://localhost:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(
            jsonEncode({
              'access_token': 'tok-live-del',
              'token_type': 'bearer',
              'user': {
                'id': 'usr-live-del',
                'username': 'liveuser',
                'email': 'live@commensys.test',
                'phone': '+6281234567890',
                'role': 'reporter',
                'verified': true,
                'display_name': 'Live User',
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'liveuser', password: 'Password123!');
    expect(auth.isAuthenticated, isTrue);

    final socket = _FakeSocket();
    final loc = LiveLocationController(locationService: LocationService(), api: api, authSession: auth);
    final evictedEvents = <Map<String, dynamic>>[];
    final osEnvelopes = <String>[];
    HomeWidgetPlatformBridge.debugEnvelopeNotificationSink = (_, body, __) async {
      osEnvelopes.add(body);
    };
    addTearDown(() => HomeWidgetPlatformBridge.debugEnvelopeNotificationSink = null);

    final widgetNotifs = WidgetNotificationController(api: api, authSession: auth);
    widgetNotifs.attachRealtime(socket: socket, enablePolling: false);
    final coherence = ReporterCoherenceController(
      api: api,
      authSession: auth,
      liveLocation: loc,
      socket: socket,
    )..onAccountDeleted = (e) {
        evictedEvents.add(e);
        widgetNotifs.handleAccountDeletedFrame(e);
      };

    // Frame targeting another user must NOT evict active session.
    socket.emit({'type': 'account.deleted', 'target_user_id': 'usr-other', 'user_id': 'usr-other'});
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(auth.isAuthenticated, isTrue);
    expect(evictedEvents, isEmpty);
    expect(osEnvelopes, isEmpty);

    // Frame targeting the signed-in user must immediately clear session & preserve Widget deletion notice.
    socket.emit({
      'type': 'account.deleted',
      'target_user_id': 'usr-live-del',
      'user_id': 'usr-live-del',
      'message': 'Akun Anda telah dihapus oleh Admin.',
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(auth.isAuthenticated, isFalse);
    expect(auth.currentSession, isNull);
    expect(evictedEvents.length, 1);
    expect(osEnvelopes.any((b) => b.contains('dihapus oleh Admin')), isTrue);
    expect(widgetNotifs.messages.any((m) => m.text.contains('dihapus oleh Admin')), isTrue);
    widgetNotifs.dispose();

    coherence.dispose();
    loc.dispose();
    socket.dispose();
    auth.dispose();
    api.dispose();
  });
}
