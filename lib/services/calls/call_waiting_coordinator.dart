import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_error_logger.dart';
import 'call_models.dart';
import 'call_rtc_engine.dart';
import 'call_signaling_transport.dart';

/// Holds WhatsApp-style call-waiting state, distinct alert tone, & busy/reject signaling.
class CallWaitingCoordinator {
  final CallRtcEngine rtc;
  final CallSignalingTransport transport;
  final VoidCallback onChanged;
  Timer? _timer;
  CallSessionInfo? _waiting;

  CallWaitingCoordinator({required this.rtc, required this.transport, required this.onChanged});

  CallSessionInfo? get waitingCall => _waiting;

  void _sendWaitingSignal(CallSessionInfo w, String sigType) {
    unawaited(
      transport
          .sendSignal(
            eventId: w.eventId,
            targetUserId: w.peerUserId,
            signalType: sigType,
            callId: w.callId,
            mediaMode: w.mediaMode,
            payload: const {'reason': 'in_another_call'},
          )
          .catchError((Object err) {
        ignoreExpectedCleanup('calls.$sigType', err);
        return const <String, dynamic>{};
      }),
    );
  }

  void onIncomingWaitingOffer(CallSessionInfo waiting) {
    _waiting = waiting;
    rtc.startCallWaitingTone();
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 45), clear);
    _sendWaitingSignal(waiting, 'busy');
    onChanged();
  }

  void clear({bool notify = true}) {
    _timer?.cancel();
    _timer = null;
    rtc.stopCallWaitingTone();
    if (_waiting != null) {
      _waiting = null;
      if (notify) onChanged();
    }
  }

  void clearIfMatches(String callId) {
    if (_waiting?.callId == callId) clear();
  }

  void decline() {
    final w = _waiting;
    if (w == null) return;
    clear();
    _sendWaitingSignal(w, 'reject');
  }

  CallSessionInfo? takeForAccept() {
    final w = _waiting;
    if (w == null) return null;
    clear(notify: false);
    return w;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    rtc.stopCallWaitingTone();
    _waiting = null;
  }
}
