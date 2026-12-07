import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_error_logger.dart';
import 'startup_timeout.dart';
import 'web_instance_scope.dart';

const String _kSavedBaseUrlKey = 'commencys_api_base_url';

abstract class AppConfigStorage {
  Future<String?> readBaseUrl();
  Future<void> writeBaseUrl(String value);
  Future<void> deleteBaseUrl();
}

class SecureAppConfigStorage implements AppConfigStorage {
  final FlutterSecureStorage _secureStorage;
  String? _memoryFallback;

  SecureAppConfigStorage([FlutterSecureStorage? storage])
      : _secureStorage = storage ?? const FlutterSecureStorage();

  String get _scopedKey => scopedStorageKey(_kSavedBaseUrlKey);

  @override
  Future<String?> readBaseUrl() async {
    try {
      final prefs = await runWithStartupTimeout(SharedPreferences.getInstance(), const Duration(milliseconds: 1500));
      final saved = prefs.getString(_scopedKey);
      if (saved != null && saved.isNotEmpty) return saved;
    } on MissingPluginException {
      // Headless tests fallback cleanly below.
    } on Exception catch (err) {
      recordHandledError('AppConfigStorage.prefsRead', err);
    }
    try {
      final legacy = await runWithStartupTimeout(_secureStorage.read(key: _scopedKey), const Duration(milliseconds: 2500));
      if (legacy != null && legacy.isNotEmpty) return legacy;
    } on MissingPluginException {
      // Expected in unit test environments.
    } on Exception catch (err) {
      recordHandledError('AppConfigStorage.secureRead', err);
    }
    return _memoryFallback;
  }

  @override
  Future<void> writeBaseUrl(String value) async {
    _memoryFallback = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_scopedKey, value);
    } on MissingPluginException {
      // Headless test fallback.
    } on Exception catch (err) {
      recordHandledError('AppConfigStorage.prefsWrite', err);
    }
  }

  @override
  Future<void> deleteBaseUrl() async {
    _memoryFallback = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_scopedKey);
    } on MissingPluginException {
      // Ignored in headless test environments.
    } on Exception catch (err) {
      recordHandledError('AppConfigStorage.prefsDelete', err);
    }
    try {
      await _secureStorage.delete(key: _scopedKey);
    } on MissingPluginException {
      // Ignored in headless test environments.
    } on Exception catch (err) {
      recordHandledError('AppConfigStorage.secureDelete', err);
    }
  }
}
