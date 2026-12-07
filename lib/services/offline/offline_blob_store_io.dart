import 'dart:io';

import '../app_error_logger.dart';

const int _kBlobOffloadThreshold = 4096;
const Map<String, String> _kBlobFields = {'photo_data': 'photo_data_file', 'voice_data': 'voice_data_file'};

Directory _blobDir() {
  final dir = Directory('${Directory.systemTemp.path}/commencys_offline_blobs');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir;
}

String _safeKey(String raw) => raw.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

Future<Map<String, dynamic>> offloadLargePayloads(String key, Map<String, dynamic> payload) async {
  final copy = Map<String, dynamic>.from(payload);
  final dir = _blobDir();
  for (final entry in _kBlobFields.entries) {
    final value = copy[entry.key];
    if (value is String && value.length > _kBlobOffloadThreshold) {
      final file = File('${dir.path}/${_safeKey(key)}_${entry.key}.b64');
      await file.writeAsString(value, flush: true);
      copy.remove(entry.key);
      copy[entry.value] = file.path;
    }
  }
  final items = copy['media_items'];
  if (items is List) {
    final nextItems = <dynamic>[];
    for (var i = 0; i < items.length; i++) {
      if (items[i] is! Map) { nextItems.add(items[i]); continue; }
      final m = Map<String, dynamic>.from(items[i] as Map);
      final b64 = m['data_base64'];
      if (b64 is String && b64.length > _kBlobOffloadThreshold) {
        final file = File('${dir.path}/${_safeKey(key)}_media_$i.b64');
        await file.writeAsString(b64, flush: true);
        m.remove('data_base64');
        m['data_base64_file'] = file.path;
      }
      nextItems.add(m);
    }
    copy['media_items'] = nextItems;
  }
  return copy;
}

Future<Map<String, dynamic>> hydrateLargePayloads(Map<String, dynamic> payload) async {
  final copy = Map<String, dynamic>.from(payload);
  for (final entry in _kBlobFields.entries) {
    final path = copy[entry.value];
    if (path is String && path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) copy[entry.key] = await file.readAsString();
      copy.remove(entry.value);
    }
  }
  final items = copy['media_items'];
  if (items is List) {
    final nextItems = <dynamic>[];
    for (final raw in items) {
      if (raw is! Map) { nextItems.add(raw); continue; }
      final m = Map<String, dynamic>.from(raw);
      final path = m.remove('data_base64_file');
      if (path is String && path.isNotEmpty) {
        final file = File(path);
        if (await file.exists()) m['data_base64'] = await file.readAsString();
      }
      nextItems.add(m);
    }
    copy['media_items'] = nextItems;
  }
  return copy;
}

Future<void> deleteOffloadedBlobs(Map<String, dynamic> payload) async {
  for (final refKey in _kBlobFields.values) {
    final path = payload[refKey];
    if (path is String && path.isNotEmpty) {
      try { final f = File(path); if (await f.exists()) await f.delete(); } on FileSystemException catch (e) { recordHandledError('OfflineBlobStore.delete', e); }
    }
  }
  final items = payload['media_items'];
  if (items is List) {
    for (final raw in items.whereType<Map<dynamic, dynamic>>()) {
      final path = raw['data_base64_file'];
      if (path is String && path.isNotEmpty) {
        try { final f = File(path); if (await f.exists()) await f.delete(); } on FileSystemException catch (e) { ignoreExpectedCleanup('OfflineBlobStore.itemDelete', e); }
      }
    }
  }
}
