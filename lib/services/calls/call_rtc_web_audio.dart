import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../app_error_logger.dart';
import 'call_models.dart';
import 'call_rtc_web_dom.dart';

/// Kalceria-adapted Web Audio ringtone synthesizer, tab title flasher, & Web Notification helper.
class CallWebAudioAndAlert {
  Timer? _ringTimer, _waitingTimer, _titleTimer;
  String? _baseTitle;
  JSObject? _audioCtx;
  web.Notification? _activeNotif;
  bool _permPrimed = false;

  /// Requests OS browser notification permission on the first user gesture so iOS/iPadOS/Android browsers allow alerts.
  void primeNotificationPermissionOnGesture() {
    if (_permPrimed) return;
    _permPrimed = true;
    guardCallWebDom('calls.web_notif_prime', () {
      final notifCtor = (web.window as JSObject).getProperty('Notification'.toJS);
      if (notifCtor == null || notifCtor.isUndefinedOrNull) return;
      if (web.Notification.permission != 'default') return;
      void requestOnce(web.Event _) {
        guardCallWebDom('calls.web_notif_req', () {
          if (web.Notification.permission == 'default') {
            unawaited(web.Notification.requestPermission().toDart.catchError((Object _) => 'default'.toJS));
          }
        });
      }
      web.window.addEventListener('pointerdown', requestOnce.toJS, web.AddEventListenerOptions(once: true));
      web.window.addEventListener('keydown', requestOnce.toJS, web.AddEventListenerOptions(once: true));
    });
  }

  void _triggerMobileVibration(List<int> pattern) {
    guardCallWebDom('calls.web_vibrate', () {
      final nav = web.window.navigator as JSObject;
      if (nav.hasProperty('vibrate'.toJS).toDart) {
        nav.callMethod('vibrate'.toJS, pattern.jsify());
      }
    });
  }

  JSObject? _ensureAudioContext() {
    if (_audioCtx != null) return _audioCtx;
    final win = web.window as JSObject;
    final ctor = win.getProperty('AudioContext'.toJS) ?? win.getProperty('webkitAudioContext'.toJS);
    if (ctor == null || ctor.isUndefinedOrNull) return null;
    return _audioCtx = guardCallWebDom('calls.web_audio_ctx', () => (ctor as JSFunction).callAsConstructor<JSObject>());
  }

  void _playTone(double freq, int delayMs, double durationS, double gainPeak, String type) {
    final ctx = _ensureAudioContext();
    if (ctx == null) return;
    Future<void>.delayed(Duration(milliseconds: delayMs), () => guardCallWebDom('calls.web_tone', () {
      if (ctx.getProperty('state'.toJS).dartify()?.toString() == 'suspended') ctx.callMethod('resume'.toJS);
      final osc = ctx.callMethod('createOscillator'.toJS) as JSObject;
      final gain = ctx.callMethod('createGain'.toJS) as JSObject;
      final dest = ctx.getProperty('destination'.toJS) as JSObject;
      final now = (ctx.getProperty('currentTime'.toJS) as JSNumber).toDartDouble;
      osc.setProperty('type'.toJS, type.toJS);
      (osc.getProperty('frequency'.toJS) as JSObject).callMethod('setValueAtTime'.toJS, freq.toJS, now.toJS);
      final g = gain.getProperty('gain'.toJS) as JSObject;
      g.callMethod('setValueAtTime'.toJS, 0.0001.toJS, now.toJS);
      g.callMethod('exponentialRampToValueAtTime'.toJS, gainPeak.toJS, (now + 0.03).toJS);
      g.callMethod('exponentialRampToValueAtTime'.toJS, 0.0001.toJS, (now + durationS).toJS);
      osc.callMethod('connect'.toJS, gain);
      gain.callMethod('connect'.toJS, dest);
      osc.callMethod('start'.toJS, now.toJS);
      osc.callMethod('stop'.toJS, (now + durationS + 0.02).toJS);
    }));
  }

  void startOutgoingTone() {
    stopAll();
    void pulse() { _playTone(440, 0, 0.42, 0.045, 'sine'); _playTone(480, 0, 0.42, 0.035, 'sine'); }
    pulse();
    _ringTimer = Timer.periodic(const Duration(milliseconds: 2400), (_) => pulse());
  }

  void startIncomingRingtone() {
    stopAll();
    void chime() {
      _playTone(587.33, 0, 0.22, 0.07, 'triangle');
      _playTone(783.99, 170, 0.28, 0.075, 'triangle');
      _playTone(987.77, 360, 0.34, 0.065, 'sine');
      _triggerMobileVibration(const [420, 220, 420]);
    }
    chime();
    _ringTimer = Timer.periodic(const Duration(milliseconds: 2100), (_) => chime());
  }

  /// Distinct softer double-beep call-waiting alert (WhatsApp-style) that plays without interrupting active call audio.
  void startCallWaitingTone() {
    stopCallWaitingTone();
    void doubleBeep() {
      _playTone(880.0, 0, 0.095, 0.032, 'sine');
      _playTone(1046.5, 145, 0.11, 0.030, 'sine');
      _triggerMobileVibration(const [90, 90, 90]);
    }
    doubleBeep();
    _waitingTimer = Timer.periodic(const Duration(milliseconds: 3200), (_) => doubleBeep());
  }

  void stopCallWaitingTone() {
    _waitingTimer?.cancel();
    _waitingTimer = null;
  }

  Future<void> showWebNotification({
    required String callerName, required CallMediaMode mediaMode,
    required String eventTitle, VoidCallback? onClick,
  }) async {
    _startTitleFlash(callerName);
    _triggerMobileVibration(const [450, 220, 450, 220, 450]);
    try {
      final notifCtor = (web.window as JSObject).getProperty('Notification'.toJS);
      if (notifCtor == null || notifCtor.isUndefinedOrNull) return;
      if (web.Notification.permission == 'default') await web.Notification.requestPermission().toDart;
      if (web.Notification.permission != 'granted') return;
      _activeNotif?.close();
      final kind = mediaMode == CallMediaMode.video ? 'Panggilan Video' : 'Panggilan Suara';
      final title = '$kind • $callerName';
      final body = '$eventTitle — Ketuk untuk menjawab panggilan Commensys';
      try {
        final opts = <String, Object>{
          'body': body,
          'icon': '/favicon.png',
          'badge': '/favicon.png',
          'tag': 'commensys-incoming-call',
          'renotify': true,
          'requireInteraction': true,
          'silent': false,
          'vibrate': [450, 220, 450, 220, 450],
        }.jsify()! as web.NotificationOptions;
        final n = web.Notification(title, opts);
        n.onclick = ((web.Event _) {
          guardCallWebDom('calls.web_notif_focus', () => (web.window as JSObject).callMethod('focus'.toJS));
          onClick?.call();
          n.close();
        }).toJS;
        _activeNotif = n;
      } on Object catch (_) {
        // Android Chrome / iPadOS PWA require ServiceWorkerRegistration.showNotification().
        await _showViaServiceWorker(title: title, body: body);
      }
    } on web.DOMException catch (err) { ignoreExpectedCleanup('calls.web_notif', err); }
    on Exception catch (err) { ignoreExpectedCleanup('calls.web_notif', err); }
    on Error catch (err, st) { recordHandledError('calls.web_notif', err, st); }
  }

  Future<void> _showViaServiceWorker({required String title, required String body}) async {
    try {
      final nav = web.window.navigator as JSObject;
      if (!nav.hasProperty('serviceWorker'.toJS).toDart) return;
      final sw = nav.getProperty('serviceWorker'.toJS) as JSObject?;
      final ready = sw?.getProperty('ready'.toJS) as JSPromise<JSObject>?;
      if (ready == null) return;
      final reg = await ready.toDart.timeout(const Duration(milliseconds: 900));
      final opts = <String, Object>{
        'body': body,
        'icon': '/favicon.png',
        'badge': '/favicon.png',
        'tag': 'commensys-incoming-call',
        'renotify': true,
        'requireInteraction': true,
        'vibrate': [450, 220, 450, 220, 450],
      }.jsify()!;
      reg.callMethod('showNotification'.toJS, title.toJS, opts);
    } on Object catch (err) {
      ignoreExpectedCleanup('calls.web_sw_notif', err);
    }
  }

  void _startTitleFlash(String callerName) {
    _stopTitleFlash();
    _baseTitle = web.document.title;
    var flip = false;
    _titleTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
      flip = !flip;
      web.document.title = flip ? 'Panggilan Masuk: $callerName' : (_baseTitle ?? 'Commensys');
    });
  }

  void _stopTitleFlash() {
    _titleTimer?.cancel();
    _titleTimer = null;
    if (_baseTitle != null) { web.document.title = _baseTitle!; _baseTitle = null; }
  }

  void stopAll() {
    _ringTimer?.cancel();
    _ringTimer = null;
    stopCallWaitingTone();
    _stopTitleFlash();
    _triggerMobileVibration(const [0]);
    guardCallWebDom('calls.web_notif_close', () => _activeNotif?.close());
    _activeNotif = null;
  }

  void dispose() {
    stopAll();
    guardCallWebDom('calls.web_audio_close', () => _audioCtx?.callMethod('close'.toJS));
    _audioCtx = null;
  }
}
