import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_error_logger.dart';
import 'envelope_notification_formatter.dart';
import 'envelope_web_alert.dart';

/// Cross-platform bridge syncing unread dot, popup intents, and Envelope OS notifications.
class HomeWidgetPlatformBridge {
  static const MethodChannel _channel = MethodChannel('com.commencys.app/home_widget');
  static ValueChanged<String>? _activePopupHandler;

  @visibleForTesting
  static Future<void> Function(String title, String body, String category)? debugEnvelopeNotificationSink;

  @visibleForTesting
  static Future<void> Function(String title, String body)? debugResponderNotificationSink;

  @visibleForTesting
  static VoidCallback? debugEnvelopeCancelSink;

  static bool get _isAndroidNative => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void primeEnvelopeNotifications() {
    if (kIsWeb) primeEnvelopeWebNotificationPermission();
  }

  static Future<void> syncUnreadDot(bool hasUnread) async {
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('setUnreadNotificationDot', {'hasUnread': hasUnread});
    } on MissingPluginException {
      // Headless unit test runner without native home-widget plugin.
    } on PlatformException catch (err) {
      recordHandledError('HomeWidget.dot', err);
    }
  }

  static Future<void> showEnvelopeNotification({
    required String body,
    String title = kEnvelopeNotificationTitle,
    String category = 'Envelope',
    VoidCallback? onOpenEnvelope,
  }) async {
    final sink = debugEnvelopeNotificationSink;
    if (sink != null) {
      await sink(title, body, category);
      return;
    }
    if (kIsWeb) {
      await showEnvelopeWebNotification(title: title, body: body, onClick: onOpenEnvelope);
      return;
    }
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('showEnvelopeNotification', {
        'title': title,
        'body': body,
        'category': category,
      });
    } on MissingPluginException {
      // Headless unit test runner without native home-widget plugin.
    } on PlatformException catch (err) {
      recordHandledError('HomeWidget.envelopeNotif', err);
    }
  }

  static Future<void> showResponderStatusNotification({
    required String body,
    String title = 'Status Relawan',
  }) async {
    final cleanBody = body.trim();
    if (cleanBody.isEmpty) return;
    final sink = debugResponderNotificationSink;
    if (sink != null) {
      await sink(title, cleanBody);
      return;
    }
    if (kIsWeb) {
      await showEnvelopeWebNotification(title: title, body: cleanBody);
      return;
    }
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('showResponderStatusNotification', {
        'title': title,
        'body': cleanBody,
      });
    } on MissingPluginException {
      // Headless unit test runner without native home-widget plugin.
    } on PlatformException catch (err) {
      recordHandledError('HomeWidget.responderNotif', err);
    }
  }

  static Future<void> cancelEnvelopeNotification() async {
    final sink = debugEnvelopeCancelSink;
    if (sink != null) {
      sink();
      return;
    }
    if (kIsWeb) {
      cancelEnvelopeWebNotification();
      return;
    }
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('cancelEnvelopeNotification');
    } on MissingPluginException {
      // Headless unit test runner without native home-widget plugin.
    } on PlatformException catch (err) {
      recordHandledError('HomeWidget.envelopeCancel', err);
    }
  }

  static Future<String?> consumeInitialPopup() async {
    if (!_isAndroidNative) return null;
    try {
      return await _channel.invokeMethod<String>('consumeInitialPopup');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (err) {
      recordHandledError('HomeWidget.popup', err);
      return null;
    }
  }

  static void attachPopupHandler(ValueChanged<String> onPopup) {
    _activePopupHandler = onPopup;
    if (!_isAndroidNative) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWidgetPopupRequested') {
        final args = call.arguments;
        final popup = args is Map ? '${args['popup'] ?? ''}'.trim() : '';
        if (popup.isNotEmpty) _activePopupHandler?.call(popup);
      }
    });
  }

  static void detachPopupHandler(ValueChanged<String> handler) {
    if (identical(_activePopupHandler, handler)) _activePopupHandler = null;
  }
}
