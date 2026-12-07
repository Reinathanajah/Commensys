import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../app_error_logger.dart';
import '../config/startup_timeout.dart';
import '../config/web_instance_scope.dart';

class SessionStorageAdapter {
  static const storageKey = 'commencys.auth.session.v1';

  final FlutterSecureStorage? _secureStorage;
  final bool _inMemoryOnly;
  final bool _usesDefaultStorage;
  final Uri? _webUriOverride;
  String? _memorySerialized;

  static FlutterSecureStorage _defaultStorage() => const FlutterSecureStorage(
    webOptions: WebOptions(publicKey: 'FlutterSecureStorage', useSessionStorage: true),
  );

  static const FlutterSecureStorage _legacyWebLocalStorage = FlutterSecureStorage(
    webOptions: WebOptions(publicKey: 'FlutterSecureStorage', useSessionStorage: false),
  );

  SessionStorageAdapter({
    FlutterSecureStorage? storage,
    bool inMemoryOnly = false,
    Uri? webUriOverride,
  })  : _inMemoryOnly = inMemoryOnly,
        _usesDefaultStorage = !inMemoryOnly && storage == null,
        _webUriOverride = webUriOverride,
        _secureStorage = inMemoryOnly ? null : (storage ?? _defaultStorage());

  String get _effectiveKey => scopedStorageKey(storageKey, uri: _webUriOverride);

  Future<String?> readRaw() async {
    if (_inMemoryOnly || _secureStorage == null) return _memorySerialized;
    try {
      final primary = await runWithStartupTimeout(_secureStorage.read(key: _effectiveKey), const Duration(milliseconds: 2500));
      if (primary != null && primary.isNotEmpty) return primary;
      if (kIsWeb && _usesDefaultStorage && resolveWebInstanceTag(uri: _webUriOverride).isEmpty) {
        final fallback = await runWithStartupTimeout(_legacyWebLocalStorage.read(key: storageKey), const Duration(milliseconds: 1200));
        if (fallback != null && fallback.isNotEmpty) {
          unawaited(_secureStorage.write(key: _effectiveKey, value: fallback).catchError((Object err) => ignoreExpectedCleanup('SessionStorage.migrate', err)));
          return fallback;
        }
      }
      return _memorySerialized;
    } on MissingPluginException {
      return _memorySerialized;
    } on Exception catch (err) {
      recordHandledError('SessionStorage.read', err);
      return _memorySerialized;
    }
  }

  Future<void> writeRaw(String value) async {
    _memorySerialized = value;
    if (_inMemoryOnly || _secureStorage == null) return;
    try {
      await _secureStorage.write(key: _effectiveKey, value: value);
      if (kIsWeb && _usesDefaultStorage && resolveWebInstanceTag(uri: _webUriOverride).isEmpty) {
        await _legacyWebLocalStorage.write(key: storageKey, value: value);
      }
    } on MissingPluginException {
      // Safe fallback for unit tests and desktop runners without keyring support.
    } on Exception catch (err) {
      recordHandledError('SessionStorage.write', err);
    }
  }

  Future<void> deleteRaw() async {
    _memorySerialized = null;
    if (_inMemoryOnly || _secureStorage == null) return;
    try {
      final key = _effectiveKey;
      await runWithStartupTimeout(_secureStorage.delete(key: key), const Duration(milliseconds: 1500));
      if (kIsWeb && _usesDefaultStorage && resolveWebInstanceTag(uri: _webUriOverride).isEmpty) {
        await runWithStartupTimeout(_legacyWebLocalStorage.delete(key: storageKey), const Duration(milliseconds: 1000));
      }
    } on MissingPluginException {
      // Ignore missing native storage plugin in VM tests.
    } on Exception catch (err) {
      recordHandledError('SessionStorage.delete', err);
    }
  }
}
