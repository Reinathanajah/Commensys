import 'package:flutter/material.dart';

String _extensionForMime(String mimeType) {
  final clean = mimeType.trim().toLowerCase().split(';').first.trim();
  switch (clean) {
    case 'image/jpeg':
    case 'image/jpg':
      return '.jpg';
    case 'image/webp':
      return '.webp';
    case 'video/mp4':
    case 'video/mp4v-es':
      return '.mp4';
    case 'video/webm':
      return '.webm';
    case 'video/quicktime':
      return '.mov';
    case 'video/x-m4v':
      return '.m4v';
    case 'video/3gpp':
      return '.3gp';
    case 'video/x-matroska':
      return '.mkv';
    default:
      return clean.startsWith('video/') ? '.mp4' : '.png';
  }
}

bool _isVirtualUri(String raw) {
  final lower = raw.trim().toLowerCase();
  return lower.startsWith('blob:') ||
      lower.startsWith('http:') ||
      lower.startsWith('https:') ||
      lower.startsWith('data:');
}

String _extractLeafName(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty || _isVirtualUri(clean)) return '';
  final sep = clean.lastIndexOf(RegExp(r'[\\/]'));
  return (sep >= 0 ? clean.substring(sep + 1) : clean).trim();
}

/// Resolves a clean display filename without exposing blob URLs or full paths.
String resolvePhotoFileName({
  String? fileName,
  required String path,
  required String mimeType,
}) {
  var candidate = _extractLeafName(fileName ?? '');
  if (candidate.isEmpty) candidate = _extractLeafName(path);
  final ext = _extensionForMime(mimeType);
  final defaultStem = mimeType.trim().toLowerCase().startsWith('video/') ? 'video' : 'foto';
  if (candidate.isEmpty) return '$defaultStem$ext';
  final dot = candidate.lastIndexOf('.');
  if (dot <= 0 || dot == candidate.length - 1) return '$candidate$ext';
  return candidate;
}

/// Preserves original filename stem while aligning extension to encoded MIME.
String syncPhotoExtensionForMime(String fileName, String mimeType) {
  final clean = resolvePhotoFileName(fileName: fileName, path: '', mimeType: mimeType);
  final dot = clean.lastIndexOf('.');
  final ext = _extensionForMime(mimeType);
  if (dot <= 0) return '$clean$ext';
  return '${clean.substring(0, dot)}$ext';
}

double _measureTextWidth(String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: 1,
    textDirection: TextDirection.ltr,
  )..layout();
  return painter.width;
}

/// Fits a filename into [maxWidth] by middle-truncating the stem while keeping extension visible (e.g. `jp.. .png` / `jp...png`).
String fitMiddleTruncatedFileName(
  String fileName, {
  required double maxWidth,
  TextStyle style = const TextStyle(fontFamily: 'Arial', fontSize: 10.0),
}) {
  final clean = fileName.trim();
  if (clean.isEmpty || maxWidth <= 0) return clean;
  if (_measureTextWidth(clean, style) <= maxWidth) return clean;

  final dot = clean.lastIndexOf('.');
  if (dot <= 0 || dot >= clean.length - 1) {
    for (var keep = clean.length - 1; keep >= 1; keep--) {
      final cand = '${clean.substring(0, keep)}..';
      if (_measureTextWidth(cand, style) <= maxWidth) return cand;
    }
    return '${clean.substring(0, 1)}..';
  }

  final stem = clean.substring(0, dot);
  final ext = clean.substring(dot);
  for (var keep = stem.length - 1; keep >= 1; keep--) {
    final cand = '${stem.substring(0, keep)}..$ext';
    if (_measureTextWidth(cand, style) <= maxWidth) return cand;
  }
  return '${stem.substring(0, 1)}..$ext';
}
