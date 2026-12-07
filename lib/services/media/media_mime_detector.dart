import 'package:flutter/services.dart';

import 'media_capture_types.dart';

final RegExp _dangerousMarkupRe = RegExp(
  r'<svg|<\?xml|<!doctype|<html|<script|<\?php|<iframe|<object|<embed|javascript:|vbscript:|on(?:error|load)\s*=',
  caseSensitive: false,
);

const List<List<int>> _disallowedFilePrefixes = [
  [0x47, 0x49, 0x46, 0x38], // GIF8
  [0x50, 0x4B, 0x03, 0x04], // ZIP/OOXML
  [0x4D, 0x5A], // MZ executable
  [0x7F, 0x45, 0x4C, 0x46], // ELF binary
];

bool _matchesBytesAt(Uint8List bytes, int offset, List<int> sig) {
  if (bytes.length < offset + sig.length) return false;
  for (var i = 0; i < sig.length; i++) {
    if (bytes[offset + i] != sig[i]) return false;
  }
  return true;
}

bool hasMaliciousOrDisallowedFileSignature(Uint8List bytes) {
  if (bytes.isEmpty) return true;
  if (_disallowedFilePrefixes.any((sig) => _matchesBytesAt(bytes, 0, sig))) return true;
  final sampleLen = bytes.length > 2048 ? 2048 : bytes.length;
  final asciiSample = String.fromCharCodes(bytes.sublist(0, sampleLen));
  return _dangerousMarkupRe.hasMatch(asciiSample);
}

String? detectCapturedImageMimeType(Uint8List bytes, {String? fileName}) {
  if (hasMaliciousOrDisallowedFileSignature(bytes)) return null;
  if (_matchesBytesAt(bytes, 0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (_matchesBytesAt(bytes, 0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'image/png';
  }
  if (_matchesBytesAt(bytes, 0, const [0x52, 0x49, 0x46, 0x46]) &&
      _matchesBytesAt(bytes, 8, const [0x57, 0x45, 0x42, 0x50])) {
    return 'image/webp';
  }
  return null;
}

const Set<String> _isoBmffBoxTags = {'ftyp', 'moov', 'mdat', 'wide', 'free'};

String? detectCapturedVideoMimeType(Uint8List bytes, {String? fileName}) {
  if (hasMaliciousOrDisallowedFileSignature(bytes) || bytes.length < 12) return null;
  final lowerName = (fileName ?? '').trim().toLowerCase();
  if (_matchesBytesAt(bytes, 0, const [0x1A, 0x45, 0xDF, 0xA3])) {
    return lowerName.endsWith('.mkv') ? 'video/x-matroska' : 'video/webm';
  }
  final boxTag = String.fromCharCodes(bytes.sublist(4, 8));
  if (!_isoBmffBoxTags.contains(boxTag)) return null;
  final brand = String.fromCharCodes(bytes.sublist(8, 12)).trim();
  if (brand == 'qt' || lowerName.endsWith('.mov')) return 'video/quicktime';
  if (brand.startsWith('3gp') || lowerName.endsWith('.3gp')) return 'video/3gpp';
  if (lowerName.endsWith('.m4v')) return 'video/x-m4v';
  return 'video/mp4';
}

MediaCaptureException classifyMediaPlatformError(Object error) {
  if (error is MediaCaptureException) return error;
  final raw = (error is PlatformException ? '${error.code} ${error.message ?? ''}' : '$error').toLowerCase();
  if (raw.contains('denied') || raw.contains('notallowed') || raw.contains('permission') || raw.contains('camera_access_denied')) {
    return const MediaCaptureException(
      MediaCaptureFailureKind.permissionDenied,
      'Izin akses kamera atau mikrofon ditolak oleh perangkat.',
    );
  }
  if (raw.contains('notfound') || raw.contains('no_available_camera') || raw.contains('unavailable') || raw.contains('no camera')) {
    return const MediaCaptureException(MediaCaptureFailureKind.deviceNotFound, 'Perangkat kamera tidak ditemukan pada perangkat ini.');
  }
  if (raw.contains('notreadable') || raw.contains('busy') || raw.contains('in_use') || raw.contains('already_active')) {
    return const MediaCaptureException(MediaCaptureFailureKind.hardwareBusy, 'Kamera sedang dipakai oleh aplikasi lain.');
  }
  return MediaCaptureException(MediaCaptureFailureKind.unsupportedFormat, 'Gagal mengakses media: $error');
}
