import '../profile_validation.dart';

final _controlOrUnsafeRe = RegExp(r'''[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\s<>"'\\]''');
final _linkedInHostRe = RegExp(r'^(?:(?:www|[a-z]{2})\.)?linkedin\.com$');
final _linkedInSlugRe = RegExp(r'^[A-Za-z0-9._%-]{2,100}$');
final _facebookHosts = {'facebook.com', 'www.facebook.com', 'm.facebook.com', 'fb.com', 'www.fb.com'};
final _facebookReserved = {
  'login', 'watch', 'marketplace', 'groups', 'events', 'photo', 'photos',
  'sharer', 'share', 'help', 'privacy', 'policies', 'pages', 'reel',
  'reels', 'stories', 'messages', 'settings', 'reg', 'recover', 'checkpoint',
};
final _facebookSlugRe = RegExp(r'^[A-Za-z0-9._-]{3,80}$');
final _facebookIdRe = RegExp(r'^[0-9]{5,22}$');

bool _hasUnsafeScheme(String trimmed) {
  final low = trimmed.toLowerCase();
  return low.startsWith('javascript:') ||
      low.startsWith('data:') ||
      low.startsWith('vbscript:') ||
      low.startsWith('file:') ||
      low.startsWith('ftp:') ||
      low.startsWith('http://');
}

ProfileFieldValidation validateLinkedInInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const ProfileFieldValidation(valid: true, normalized: '');
  if (trimmed.length > 240 || _controlOrUnsafeRe.hasMatch(trimmed)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Tautan LinkedIn mengandung karakter tidak aman.');
  }
  if (_hasUnsafeScheme(trimmed)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Tautan LinkedIn wajib menggunakan HTTPS.');
  }
  var candidate = trimmed;
  if (!candidate.contains('://') && !RegExp(r'^(?:(?:www|[a-z]{2})\.)?linkedin\.com/', caseSensitive: false).hasMatch(candidate)) {
    final cleanSlug = candidate.replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'^in/', caseSensitive: false), '').replaceAll(RegExp(r'/+$'), '');
    candidate = 'https://www.linkedin.com/in/$cleanSlug';
  }
  final withProto = candidate.toLowerCase().startsWith('https://') ? candidate : 'https://$candidate';
  final uri = Uri.tryParse(withProto);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Format tautan LinkedIn tidak valid.');
  }
  final host = uri.host.toLowerCase();
  if (!_linkedInHostRe.hasMatch(host)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Domain URL harus mengarah ke LinkedIn resmi.');
  }
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.length < 2 || (segs[0].toLowerCase() != 'in' && segs[0].toLowerCase() != 'pub') || !_linkedInSlugRe.hasMatch(segs[1])) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Gunakan format https://www.linkedin.com/in/username');
  }
  return ProfileFieldValidation(valid: true, normalized: 'https://www.linkedin.com/in/${segs[1]}');
}

ProfileFieldValidation validateFacebookInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const ProfileFieldValidation(valid: true, normalized: '');
  if (trimmed.length > 240 || _controlOrUnsafeRe.hasMatch(trimmed)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Tautan Facebook mengandung karakter tidak aman.');
  }
  if (_hasUnsafeScheme(trimmed)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Tautan Facebook wajib menggunakan HTTPS.');
  }
  var candidate = trimmed;
  if (!candidate.contains('://') && !RegExp(r'^(?:www\.|m\.)?(?:facebook|fb)\.com/', caseSensitive: false).hasMatch(candidate)) {
    final cleanSlug = candidate.replaceFirst(RegExp(r'^[@/]+'), '').replaceAll(RegExp(r'/+$'), '');
    candidate = 'https://www.facebook.com/$cleanSlug';
  }
  final withProto = candidate.toLowerCase().startsWith('https://') ? candidate : 'https://$candidate';
  final uri = Uri.tryParse(withProto);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Format tautan Facebook tidak valid.');
  }
  if (!_facebookHosts.contains(uri.host.toLowerCase())) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Domain URL harus mengarah ke Facebook resmi.');
  }
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.isEmpty) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Gunakan format https://www.facebook.com/username');
  }
  final first = segs.first;
  if (first.toLowerCase() == 'profile.php') {
    final id = (uri.queryParameters['id'] ?? '').trim();
    if (!_facebookIdRe.hasMatch(id)) {
      return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'ID profil Facebook tidak valid.');
    }
    return ProfileFieldValidation(valid: true, normalized: 'https://www.facebook.com/profile.php?id=$id');
  }
  if (_facebookReserved.contains(first.toLowerCase()) || !_facebookSlugRe.hasMatch(first)) {
    return ProfileFieldValidation(valid: false, normalized: trimmed, errorMessage: 'Tautan profil Facebook tidak valid.');
  }
  return ProfileFieldValidation(valid: true, normalized: 'https://www.facebook.com/$first');
}

/// Returns a safe canonical HTTPS launch URL for LinkedIn, Instagram, or Facebook, or null if empty/invalid.
String? canonicalSocialLaunchUrl(String platform, String? raw) {
  final trimmed = (raw ?? '').trim();
  if (trimmed.isEmpty) return null;
  switch (platform.trim().toLowerCase()) {
    case 'linkedin':
      final res = validateLinkedInInput(trimmed);
      return res.valid && res.normalized.isNotEmpty ? res.normalized : null;
    case 'instagram':
      final res = validateInstagramInput(trimmed);
      return res.valid && res.normalized.isNotEmpty ? 'https://www.instagram.com/${res.normalized}/' : null;
    case 'facebook':
      final res = validateFacebookInput(trimmed);
      return res.valid && res.normalized.isNotEmpty ? res.normalized : null;
    default:
      return null;
  }
}
