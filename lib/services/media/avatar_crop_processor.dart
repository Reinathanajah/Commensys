import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_error_logger.dart';
import 'media_mime_detector.dart';

export 'crop_image_encoder.dart' show CropImageDimensions, cropAndEncodePhoto, decodeImageDimensions, tryDownscaleOversizedImage;

const List<Color> kDefaultAvatarColors = [
  Color(0xFF1D4ED8),
  Color(0xFF0E295E),
  Color(0xFF0369A1),
  Color(0xFF0F766E),
  Color(0xFF3730A3),
  Color(0xFF1E40AF),
  Color(0xFF0E7490),
  Color(0xFF334155),
];

Color resolveDefaultAvatarColor(String? rawKey, {String? hexOverride}) {
  if (hexOverride != null && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hexOverride.trim())) {
    final parsed = int.tryParse(hexOverride.trim().substring(1), radix: 16);
    if (parsed != null) return Color(0xFF000000 | parsed);
  }
  final key = (rawKey ?? '').trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();
  final effective = key.isEmpty ? 'commensys' : key;
  final sum = effective.codeUnits.fold<int>(0, (acc, c) => acc + c);
  return kDefaultAvatarColors[sum.abs() % kDefaultAvatarColors.length];
}

String buildAvatarDataUri(Uint8List bytes, String mimeType) {
  final canonical = mimeType.toLowerCase() == 'image/jpg' ? 'image/jpeg' : mimeType.toLowerCase();
  return 'data:$canonical;base64,${base64Encode(bytes)}';
}

final Map<String, Uint8List> _decodedAvatarCache = <String, Uint8List>{};

Uint8List? decodeBase64AvatarUri(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final trimmed = raw.trim();
  final cached = _decodedAvatarCache.remove(trimmed);
  if (cached != null) {
    _decodedAvatarCache[trimmed] = cached;
    return cached;
  }
  try {
    final clean = trimmed.contains(',') ? trimmed.split(',').last : trimmed;
    final bytes = base64Decode(clean.replaceAll(RegExp(r'\s+'), ''));
    if (bytes.isEmpty || hasMaliciousOrDisallowedFileSignature(bytes)) return null;
    if (trimmed.length <= 2 * 1024 * 1024) {
      if (_decodedAvatarCache.length >= 12) _decodedAvatarCache.remove(_decodedAvatarCache.keys.first);
      _decodedAvatarCache[trimmed] = bytes;
    }
    return bytes;
  } on FormatException catch (err) {
    ignoreExpectedCleanup('media.avatar_decode', err);
    return null;
  }
}
