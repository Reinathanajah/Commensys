import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../app_config.dart';
import 'ws_backoff_policy.dart';

const List<Duration> kDefaultWsBackoffDelays = [
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 5),
  Duration(seconds: 15),
];

WsBackoffPolicy buildDefaultWsBackoff(List<Duration>? delays) =>
    WsBackoffPolicy(delays: delays ?? kDefaultWsBackoffDelays);

String? resolveDefaultWsConfiguredUrl(String? activeUrl, String? explicitUrl) =>
    activeUrl ?? explicitUrl ?? AppConfig.wsUrlFor(AppConfig.baseUrl);

Timer startWsHeartbeatTimer(Duration interval, void Function() onBeat) =>
    Timer.periodic(interval, (_) => onBeat());

void watchWsChannelReady({
  required WebSocketChannel channel,
  required bool Function() isActive,
  required VoidCallback onReady,
  required VoidCallback onError,
}) {
  unawaited(
    channel.ready.then(
      (_) {
        if (isActive()) onReady();
      },
      onError: (Object err, StackTrace _) {
        debugPrint('[CoordinationSocket] Handshake failed: $err');
        if (isActive()) onError();
      },
    ),
  );
}
