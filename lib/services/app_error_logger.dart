import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api/api_http_exception.dart';

class HandledErrorEntry {
  final String area;
  final String message;
  final String errorType;
  final DateTime timestamp;

  const HandledErrorEntry({
    required this.area,
    required this.message,
    required this.errorType,
    required this.timestamp,
  });
}

const int _kMaxLoggedErrors = 100;
final List<HandledErrorEntry> _recentHandledErrors = <HandledErrorEntry>[];

List<HandledErrorEntry> get recentHandledErrors => List<HandledErrorEntry>.unmodifiable(_recentHandledErrors);

@visibleForTesting
void clearHandledErrorLogForTests() => _recentHandledErrors.clear();

/// Records an operational/handled error with context so failures stay observable in logs and tests.
void recordHandledError(String area, Object error, [StackTrace? stackTrace]) {
  final entry = HandledErrorEntry(
    area: area,
    message: '$error',
    errorType: '${error.runtimeType}',
    timestamp: DateTime.now().toUtc(),
  );
  _recentHandledErrors.add(entry);
  if (_recentHandledErrors.length > _kMaxLoggedErrors) {
    _recentHandledErrors.removeAt(0);
  }
  debugPrint('[$area] ${error.runtimeType}: $error');
}

/// Logs benign disposal/teardown errors without treating them as active faults.
void ignoreExpectedCleanup(String area, Object error) {
  debugPrint('[$area] cleanup ignored (${error.runtimeType})');
}

String _extractDetailFromJson(String rawBody) {
  if (rawBody.trim().isEmpty) return '';
  try {
    final parsed = jsonDecode(rawBody);
    if (parsed is Map) {
      for (final key in const ['detail', 'message', 'error']) {
        final v = parsed[key];
        if (v is String && v.trim().isNotEmpty) return v.trim();
        if (key == 'detail' && v is List && v.isNotEmpty) {
          final first = v.first;
          if (first is Map && first['msg'] != null) {
            return first['msg'].toString().replaceFirst('Value error, ', '').trim();
          }
        }
      }
    }
  } on FormatException {
    return '';
  }
  return '';
}

/// Maps typed network/API errors into honest, user-readable Indonesian feedback.
String extractReadableApiError(
  Object error, {
  String fallback = 'Terjadi gangguan saat menghubungi server.',
}) {
  if (error is ApiHttpException) {
    final detail = _extractDetailFromJson(error.responseBody);
    if (detail.isNotEmpty) return detail;
    if (error.statusCode == 401) return 'Sesi login berakhir. Silakan masuk kembali.';
    if (error.statusCode == 403) return 'Anda tidak memiliki izin untuk aksi ini.';
    if (error.statusCode == 404) return 'Data tidak ditemukan.';
    if (error.statusCode == 429) return 'Terlalu banyak percobaan. Coba lagi beberapa saat lagi.';
    if (error.statusCode >= 500) return 'Server sedang bermasalah (${error.statusCode}).';
    return 'Permintaan ditolak (${error.statusCode}).';
  }
  if (error is TimeoutException) {
    return 'Koneksi ke server habis waktu. Periksa jaringan Anda.';
  }
  if (isRetryableNetworkError(error) || error is http.ClientException) {
    return 'Tidak dapat terhubung ke server. Periksa koneksi Anda.';
  }
  return fallback;
}
