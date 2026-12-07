import 'package:flutter/foundation.dart';

import 'app_error_logger.dart';
import 'config/app_config_store.dart';
import 'config/web_instance_scope.dart';

// Runtime service URL configuration shared by REST and WebSocket adapters.
class AppConfig {
  static String? _baseUrlOverride;
  static AppConfigStorage _storage = SecureAppConfigStorage();
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'http://127.0.0.1:8000',
  );
  static final ValueNotifier<String> _baseUrlNotifier =
      ValueNotifier<String>(defaultBaseUrl);

  static String get baseUrl => _baseUrlOverride ?? defaultBaseUrl;

  static ValueListenable<String> get baseUrlListenable => _baseUrlNotifier;

  static void configureStorage(AppConfigStorage storage) {
    _storage = storage;
  }

  static String normalizeAndValidate(String value) {
    final normalized = value.trim().replaceFirst(RegExp(r'/$'), '');
    final parsed = Uri.tryParse(normalized);
    if (parsed == null ||
        !parsed.hasScheme ||
        parsed.host.isEmpty ||
        (parsed.scheme != 'http' && parsed.scheme != 'https')) {
      throw ArgumentError.value(value, 'value', 'Must be a valid HTTP(S) URL');
    }
    return normalized;
  }

  static void setBaseUrl(String value) {
    final normalized = normalizeAndValidate(value);
    _baseUrlOverride = normalized;
    _baseUrlNotifier.value = normalized;
  }

  static Future<String> loadSavedBaseUrl({Uri? webUriOverride}) async {
    final uriOverride = resolveWebApiOverride(uri: webUriOverride);
    if (uriOverride != null) {
      try {
        setBaseUrl(uriOverride);
        return baseUrl;
      } on ArgumentError catch (err) {
        recordHandledError('AppConfig', err);
      } on FormatException catch (err) {
        recordHandledError('AppConfig', err);
      }
    }
    final saved = await _storage.readBaseUrl();
    if (saved != null && saved.trim().isNotEmpty) {
      try {
        final effective = (kIsWeb && saved.trim().replaceFirst(RegExp(r'/$'), '') == 'http://localhost:8000')
            ? 'http://127.0.0.1:8000'
            : saved;
        setBaseUrl(effective);
        return baseUrl;
      } on ArgumentError catch (err) {
        recordHandledError('AppConfig', err);
      } on FormatException catch (err) {
        recordHandledError('AppConfig', err);
      }
    }
    final webDefault = resolveWebLoopbackApiDefault(uri: webUriOverride);
    if (webDefault != null && baseUrl == defaultBaseUrl) {
      try {
        setBaseUrl(webDefault);
      } on ArgumentError catch (err) {
        recordHandledError('AppConfig', err);
      } on FormatException catch (err) {
        recordHandledError('AppConfig', err);
      }
    }
    return baseUrl;
  }

  static Future<void> saveBaseUrl(String value) async {
    final normalized = normalizeAndValidate(value);
    await _storage.writeBaseUrl(normalized);
    _baseUrlOverride = normalized;
    _baseUrlNotifier.value = normalized;
  }

  static Future<void> resetBaseUrl() async {
    await _storage.deleteBaseUrl();
    _baseUrlOverride = null;
    _baseUrlNotifier.value = defaultBaseUrl;
  }

  static String wsUrlFor(String baseUrl) {
    final parsed = Uri.parse(baseUrl);
    final scheme = parsed.scheme == 'https' ? 'wss' : 'ws';
    return parsed.replace(scheme: scheme, path: '/ws/alerts').toString();
  }
}
