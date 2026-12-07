import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../app_error_logger.dart';

const String kEnvelopeWebNotificationTag = 'commensys-envelope-message';

web.Notification? _activeEnvelopeNotif;
JSObject? _envelopeAudioCtx;
bool _envelopePermPrimed = false;

void _guardDom(String tag, void Function() fn) {
  try {
    fn();
  } on Object catch (err) {
    ignoreExpectedCleanup(tag, err);
  }
}

void _playEnvelopeChimeAndVibrate() {
  _guardDom('envelope.web_vibrate', () {
    final nav = web.window.navigator as JSObject;
    if (nav.hasProperty('vibrate'.toJS).toDart) {
      nav.callMethod('vibrate'.toJS, [110, 55, 110].jsify());
    }
  });
  _guardDom('envelope.web_chime', () {
    final win = web.window as JSObject;
    final ctor = win.getProperty('AudioContext'.toJS) ?? win.getProperty('webkitAudioContext'.toJS);
    if (ctor == null || ctor.isUndefinedOrNull) return;
    _envelopeAudioCtx ??= (ctor as JSFunction).callAsConstructor<JSObject>();
    final ctx = _envelopeAudioCtx!;
    if (ctx.getProperty('state'.toJS).dartify()?.toString() == 'suspended') {
      ctx.callMethod('resume'.toJS);
    }
    final now = (ctx.getProperty('currentTime'.toJS) as JSNumber).toDartDouble;
    final dest = ctx.getProperty('destination'.toJS) as JSObject;
    for (final (freq, offset) in const [(659.25, 0.0), (880.0, 0.11)]) {
      final osc = ctx.callMethod('createOscillator'.toJS) as JSObject;
      final gain = ctx.callMethod('createGain'.toJS) as JSObject;
      osc.setProperty('type'.toJS, 'sine'.toJS);
      (osc.getProperty('frequency'.toJS) as JSObject).callMethod('setValueAtTime'.toJS, freq.toJS, (now + offset).toJS);
      final g = gain.getProperty('gain'.toJS) as JSObject;
      g.callMethod('setValueAtTime'.toJS, 0.0001.toJS, (now + offset).toJS);
      g.callMethod('exponentialRampToValueAtTime'.toJS, 0.055.toJS, (now + offset + 0.02).toJS);
      g.callMethod('exponentialRampToValueAtTime'.toJS, 0.0001.toJS, (now + offset + 0.18).toJS);
      osc.callMethod('connect'.toJS, gain);
      gain.callMethod('connect'.toJS, dest);
      osc.callMethod('start'.toJS, (now + offset).toJS);
      osc.callMethod('stop'.toJS, (now + offset + 0.2).toJS);
    }
  });
}

/// Primes browser Notification permission on first user gesture for Envelope OS alerts.
void primeEnvelopeWebNotificationPermission() {
  if (_envelopePermPrimed) return;
  _envelopePermPrimed = true;
  _guardDom('envelope.web_notif_prime', () {
    final ctor = (web.window as JSObject).getProperty('Notification'.toJS);
    if (ctor == null || ctor.isUndefinedOrNull) return;
    if (web.Notification.permission != 'default') return;
    void requestOnce(web.Event _) {
      _guardDom('envelope.web_notif_req', () {
        if (web.Notification.permission == 'default') {
          unawaited(web.Notification.requestPermission().toDart.catchError((Object _) => 'default'.toJS));
        }
      });
    }
    web.window.addEventListener('pointerdown', requestOnce.toJS, web.AddEventListenerOptions(once: true));
    web.window.addEventListener('keydown', requestOnce.toJS, web.AddEventListenerOptions(once: true));
  });
}

/// Dispatches an OS-level browser/PWA notification strictly separated from In-App Call alerts.
Future<void> showEnvelopeWebNotification({
  required String title,
  required String body,
  VoidCallback? onClick,
}) async {
  _playEnvelopeChimeAndVibrate();
  try {
    final ctor = (web.window as JSObject).getProperty('Notification'.toJS);
    if (ctor == null || ctor.isUndefinedOrNull) return;
    if (web.Notification.permission == 'default') {
      await web.Notification.requestPermission().toDart;
    }
    if (web.Notification.permission != 'granted') return;
    _activeEnvelopeNotif?.close();
    final opts = <String, Object>{
      'body': body,
      'icon': '/favicon.png',
      'badge': '/favicon.png',
      'tag': kEnvelopeWebNotificationTag,
      'renotify': true,
      'requireInteraction': false,
      'silent': false,
    };
    try {
      final n = web.Notification(title, opts.jsify()! as web.NotificationOptions);
      n.onclick = ((web.Event _) {
        _guardDom('envelope.web_notif_focus', () => (web.window as JSObject).callMethod('focus'.toJS));
        onClick?.call();
        n.close();
      }).toJS;
      _activeEnvelopeNotif = n;
    } on Object catch (_) {
      await _showViaServiceWorker(title: title, opts: opts);
    }
  } on web.DOMException catch (err) {
    ignoreExpectedCleanup('envelope.web_notif', err);
  } on Exception catch (err) {
    ignoreExpectedCleanup('envelope.web_notif', err);
  } on Error catch (err, st) {
    recordHandledError('envelope.web_notif', err, st);
  }
}

Future<void> _showViaServiceWorker({required String title, required Map<String, Object> opts}) async {
  try {
    final nav = web.window.navigator as JSObject;
    if (!nav.hasProperty('serviceWorker'.toJS).toDart) return;
    final sw = nav.getProperty('serviceWorker'.toJS) as JSObject?;
    final ready = sw?.getProperty('ready'.toJS) as JSPromise<JSObject>?;
    if (ready == null) return;
    final reg = await ready.toDart.timeout(const Duration(milliseconds: 900));
    reg.callMethod('showNotification'.toJS, title.toJS, opts.jsify()!);
  } on Object catch (err) {
    ignoreExpectedCleanup('envelope.web_sw_notif', err);
  }
}

void cancelEnvelopeWebNotification() {
  _guardDom('envelope.web_notif_close', () => _activeEnvelopeNotif?.close());
  _activeEnvelopeNotif = null;
}
