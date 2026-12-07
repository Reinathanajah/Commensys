import 'package:flutter/foundation.dart' show kIsWeb;

class MagicResetLinkParams {
  final String token;
  final String email;

  const MagicResetLinkParams({required this.token, required this.email});
}

MagicResetLinkParams? parseMagicResetLink(Uri? uri) {
  if (uri == null) return null;
  final tok = (uri.queryParameters['reset_token'] ?? '').trim();
  if (tok.isEmpty) return null;
  final mode = (uri.queryParameters['mode'] ?? '').trim().toLowerCase();
  if (mode.isNotEmpty && mode != 'reset-password') return null;
  return MagicResetLinkParams(
    token: tok,
    email: (uri.queryParameters['email'] ?? '').trim(),
  );
}

String? resolveBrowserOriginForMagicLink() {
  if (!kIsWeb) return null;
  final uri = Uri.base;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri.origin;
}
