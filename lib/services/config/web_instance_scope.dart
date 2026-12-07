import 'package:flutter/foundation.dart';

final RegExp _validTagRe = RegExp(r'^[a-zA-Z0-9_-]{1,32}$');

/// Extracts an optional `?instance=<id>` sandbox namespace from the active browser URL.
String resolveWebInstanceTag({Uri? uri}) {
  if (!kIsWeb && uri == null) return '';
  final target = uri ?? Uri.base;
  final raw = (target.queryParameters['instance'] ?? '').trim();
  return _validTagRe.hasMatch(raw) ? raw : '';
}

/// Resolves an explicit `?api=<http(s)://...>` sandbox backend override from browser URL.
String? resolveWebApiOverride({Uri? uri}) {
  if (!kIsWeb && uri == null) return null;
  final target = uri ?? Uri.base;
  final raw = (target.queryParameters['api'] ?? '').trim().replaceFirst(RegExp(r'/$'), '');
  if (raw.isEmpty) return null;
  final parsed = Uri.tryParse(raw);
  if (parsed == null || parsed.host.isEmpty || (parsed.scheme != 'http' && parsed.scheme != 'https')) {
    return null;
  }
  return raw;
}

/// Aligns loopback API host (`127.0.0.1` / `localhost`) to IPv4 127.0.0.1:8000 so Windows never stalls on IPv6 ::1.
String? resolveWebLoopbackApiDefault({Uri? uri}) {
  if (!kIsWeb && uri == null) return null;
  final target = uri ?? Uri.base;
  if (target.host == '127.0.0.1' || target.host == 'localhost') {
    return 'http://127.0.0.1:8000';
  }
  return null;
}

/// Scopes storage keys per web instance so distinct A/B sandbox tabs never collide.
String scopedStorageKey(String baseKey, {Uri? uri}) {
  final tag = resolveWebInstanceTag(uri: uri);
  return tag.isEmpty ? baseKey : '$baseKey.$tag';
}
