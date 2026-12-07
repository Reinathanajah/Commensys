import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_error_logger.dart';
import '../config/web_instance_scope.dart';
import 'offline_blob_store.dart';
import 'queued_submission.dart';

const String _kOfflineQueueKey = 'commencys_offline_submission_queue';

abstract class OfflineQueueStore {
  Future<List<QueuedSubmission>> loadAll();
  Future<void> saveAll(List<QueuedSubmission> items);
}

class MemoryOfflineQueueStore implements OfflineQueueStore {
  List<QueuedSubmission> _items = [];

  @override
  Future<List<QueuedSubmission>> loadAll() async => List.unmodifiable(_items);

  @override
  Future<void> saveAll(List<QueuedSubmission> items) async {
    _items = List<QueuedSubmission>.from(items);
  }
}

class SecureOfflineQueueStore implements OfflineQueueStore {
  final FlutterSecureStorage _storage;
  String? _fallbackJson;

  SecureOfflineQueueStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  String get _scopedKey => scopedStorageKey(_kOfflineQueueKey);

  @override
  Future<List<QueuedSubmission>> loadAll() async {
    String? raw = _fallbackJson;
    final key = _scopedKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(key) ?? raw;
    } on MissingPluginException {
      // Headless unit test environment.
    } on Exception catch (err) {
      recordHandledError('OfflineQueueStore.prefsRead', err);
    }
    if (raw == null || raw.isEmpty) {
      try {
        raw = await _storage.read(key: key) ?? raw;
      } on MissingPluginException {
        // Fallback to in-memory copy in tests.
      } on Exception catch (err) {
        recordHandledError('OfflineQueueStore.secureRead', err);
      }
    }
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw) as List<dynamic>;
    final out = <QueuedSubmission>[];
    for (final entry in decoded.whereType<Map<dynamic, dynamic>>()) {
      final map = Map<String, dynamic>.from(entry);
      final rawPayload = Map<String, dynamic>.from(map['payload'] as Map? ?? const {});
      map['payload'] = await hydrateLargePayloads(rawPayload);
      out.add(QueuedSubmission.fromMap(map));
    }
    return out;
  }

  @override
  Future<void> saveAll(List<QueuedSubmission> items) async {
    final serialized = <Map<String, dynamic>>[];
    for (final item in items) {
      final map = item.toMap();
      map['payload'] = await offloadLargePayloads(item.idempotencyKey, item.payload);
      serialized.add(map);
    }
    final encoded = jsonEncode(serialized);
    _fallbackJson = encoded;
    final key = _scopedKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, encoded);
      return;
    } on MissingPluginException {
      // Headless unit test environment.
    } on Exception catch (err) {
      recordHandledError('OfflineQueueStore.prefsWrite', err);
    }
    try {
      await _storage.write(key: key, value: encoded);
    } on MissingPluginException {
      // Ignored in headless tests.
    } on Exception catch (err) {
      recordHandledError('OfflineQueueStore.secureWrite', err);
    }
  }
}
