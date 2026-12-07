import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../app_error_logger.dart';
import 'ws_backoff_policy.dart';
import 'ws_connection_helper.dart';
import 'ws_uri_resolver.dart';

typedef WebSocketChannelFactory = WebSocketChannel Function(Uri uri);

class CoordinationSocket {
  final String? _explicitUrl;
  final WebSocketChannelFactory _channelFactory;
  final Duration heartbeatInterval;
  final WsBackoffPolicy _backoff;
  final StreamController<Map<String, dynamic>> _controller = StreamController<Map<String, dynamic>>.broadcast();
  final ValueNotifier<bool> _connected = ValueNotifier<bool>(false);

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  String? _activeUrl;
  String? _authToken;
  bool _manualDisconnect = false;
  bool _disposed = false;

  CoordinationSocket({
    String? url,
    String? authToken,
    WebSocketChannelFactory? channelFactory,
    this.heartbeatInterval = const Duration(seconds: 25),
    List<Duration>? backoffDelays,
  })  : _explicitUrl = url,
        _authToken = authToken,
        _channelFactory = channelFactory ?? WebSocketChannel.connect,
        _backoff = buildDefaultWsBackoff(backoffDelays);

  String? get configuredUrl => resolveDefaultWsConfiguredUrl(_activeUrl, _explicitUrl);
  bool get isConnected => _connected.value;
  ValueListenable<bool> get connectionState => _connected;
  int get reconnectAttempts => _backoff.attemptCount;
  Stream<Map<String, dynamic>> get messages => _controller.stream;

  void connect({String? url, String? authToken, bool clearAuthToken = false}) {
    if (_disposed) return;
    _manualDisconnect = false;
    if (url != null) _activeUrl = url;
    if (clearAuthToken) {
      _authToken = null;
    } else if (authToken != null) {
      _authToken = authToken.trim().isEmpty ? null : authToken;
    }
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _openChannel();
  }

  void _openChannel() {
    if (_disposed || _manualDisconnect) return;
    _closeActiveChannel();
    final target = resolveCoordinationWsUri(
      activeUrl: _activeUrl, explicitUrl: _explicitUrl, authToken: _authToken,
    );
    try {
      final channel = _channelFactory(target);
      _channel = channel;
      _subscription = channel.stream.listen(
        _handleIncoming,
        onError: (Object err) {
          debugPrint('[CoordinationSocket] Stream error: $err');
          if (identical(_channel, channel)) _handleDrop();
        },
        onDone: () { if (identical(_channel, channel)) _handleDrop(); },
        cancelOnError: true,
      );
      watchWsChannelReady(
        channel: channel,
        isActive: () => !_disposed && !_manualDisconnect && identical(_channel, channel),
        onReady: () {
          _connected.value = true;
          _backoff.reset();
          _heartbeatTimer?.cancel();
          _heartbeatTimer = startWsHeartbeatTimer(heartbeatInterval, () {
            if (!_disposed && _connected.value) send({'type': 'ping'});
          });
        },
        onError: _handleDrop,
      );
    } on ArgumentError catch (err) { recordHandledError('CoordinationSocket.connect', err); _handleDrop(); }
    on Exception catch (err) { recordHandledError('CoordinationSocket.connect', err); _handleDrop(); }
  }

  void _handleIncoming(dynamic raw) {
    if (_disposed) return;
    final frame = decodeCoordinationWsFrame(raw);
    if (frame != null) _controller.add(frame);
  }

  void _handleDrop() {
    _closeActiveChannel();
    if (_connected.value) _connected.value = false;
    if (_disposed || _manualDisconnect) return;
    _reconnectTimer ??= _backoff.schedule(() {
      _reconnectTimer = null;
      _openChannel();
    });
  }

  void _closeActiveChannel() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close();
    _channel = null;
  }

  void send(Map<String, dynamic> message) {
    final channel = _channel;
    if (channel == null || !_connected.value) return;
    try {
      channel.sink.add(jsonEncode(message));
    } on StateError catch (err) { recordHandledError('CoordinationSocket.send', err); }
    on Exception catch (err) { recordHandledError('CoordinationSocket.send', err); }
  }

  void disconnect() {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeActiveChannel();
    if (_connected.value) _connected.value = false;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    disconnect();
    _connected.dispose();
    _controller.close();
  }
}
