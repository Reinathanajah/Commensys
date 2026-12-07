import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth_session_service.dart';
import '../relations/user_relations_controller.dart';
import '../websocket_service.dart';

/// Manages WebSocket, connection-recovery, auth-session, relation-filter, and polling subscriptions.
class WidgetNotificationBindings {
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  VoidCallback? _wsConnListener, _authListener, _relListener;
  CoordinationSocket? _socket;
  AuthSessionService? _auth;
  UserRelationsController? _relations;
  Timer? _pollTimer;
  bool _wasWsConnected = false;

  void attach({
    required CoordinationSocket? socket,
    required AuthSessionService? authSession,
    required UserRelationsController? relations,
    required Duration? pollInterval,
    required void Function(Map<String, dynamic>) onFrame,
    required VoidCallback onReconnect,
    required VoidCallback onAuthChanged,
    required VoidCallback onRelationsChanged,
    required VoidCallback onPollTick,
  }) {
    detach();
    if (socket != null) {
      _socket = socket;
      _wasWsConnected = socket.isConnected;
      _wsSub = socket.messages.listen(onFrame);
      _wsConnListener = () {
        final connected = socket.isConnected;
        if (connected && !_wasWsConnected) onReconnect();
        _wasWsConnected = connected;
      };
      socket.connectionState.addListener(_wsConnListener!);
    }
    if (authSession != null) {
      _auth = authSession;
      _authListener = onAuthChanged;
      authSession.sessionNotifier.addListener(_authListener!);
    }
    if (relations != null) {
      _relations = relations;
      _relListener = onRelationsChanged;
      relations.addListener(_relListener!);
    }
    if (pollInterval != null) {
      _pollTimer = Timer.periodic(pollInterval, (_) => onPollTick());
    }
  }

  void detach() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    if (_wsConnListener != null) _socket?.connectionState.removeListener(_wsConnListener!);
    if (_authListener != null) _auth?.sessionNotifier.removeListener(_authListener!);
    if (_relListener != null) _relations?.removeListener(_relListener!);
    _wsConnListener = _authListener = _relListener = null;
    _socket = null;
    _auth = null;
    _relations = null;
  }
}
