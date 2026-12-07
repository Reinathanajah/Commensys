export 'indonesian_phone_validation.dart';
import 'app_error_logger.dart';

/// Validasi input profil mandiri Commensys (WhatsApp, bio, username, display name).
class ProfileFieldValidation {
  final bool valid;
  final String normalized;
  final String? errorMessage;

  const ProfileFieldValidation({
    required this.valid,
    required this.normalized,
    this.errorMessage,
  });
}

ProfileFieldValidation validateWhatsAppInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const ProfileFieldValidation(valid: true, normalized: '');
  }
  if (RegExp(r'[^0-9+\-\s()]').hasMatch(trimmed)) {
    return ProfileFieldValidation(
      valid: false,
      normalized: trimmed,
      errorMessage: 'Nomor WhatsApp hanya boleh berisi angka dan +, -, spasi.',
    );
  }
  final digitsOnly = trimmed.replaceAll(RegExp(r'[\s\-()]'), '');
  final validPattern = RegExp(
    r'^(?:08[1-9][0-9]{7,11}|\+?628[1-9][0-9]{7,11}|\+[1-9][0-9]{8,14})$',
  );
  if (!validPattern.hasMatch(digitsOnly)) {
    return ProfileFieldValidation(
      valid: false,
      normalized: trimmed,
      errorMessage: 'Gunakan format 08... atau +628... yang valid.',
    );
  }
  return ProfileFieldValidation(valid: true, normalized: digitsOnly);
}

ProfileFieldValidation validateInstagramInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const ProfileFieldValidation(valid: true, normalized: '');
  }

  var handle = trimmed;
  if (RegExp(r'^(?:https?://|(?:www\.)?instagram\.com)', caseSensitive: false)
      .hasMatch(handle)) {
    try {
      final withProto = RegExp(r'^https?://', caseSensitive: false).hasMatch(handle)
          ? handle
          : 'https://$handle';
      final uri = Uri.parse(withProto);
      final host = uri.host.toLowerCase();
      if (host != 'instagram.com' && host != 'www.instagram.com') {
        return ProfileFieldValidation(
          valid: false,
          normalized: trimmed,
          errorMessage: 'URL harus mengarah ke instagram.com.',
        );
      }
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segs.isEmpty ||
          const {'p', 'reel', 'reels', 'stories', 'explore'}
              .contains(segs.first.toLowerCase())) {
        return ProfileFieldValidation(
          valid: false,
          normalized: trimmed,
          errorMessage: 'Masukkan tautan profil Instagram, bukan tautan konten.',
        );
      }
      handle = segs.first;
    } on FormatException catch (err) {
      ignoreExpectedCleanup('ProfileInstagram', err);
      return ProfileFieldValidation(
        valid: false,
        normalized: trimmed,
        errorMessage: 'Format tautan Instagram tidak valid.',
      );
    }
  }

  if (handle.startsWith('@')) {
    handle = handle.substring(1);
  }

  if (handle.isEmpty ||
      handle.length > 30 ||
      !RegExp(r'^[a-zA-Z0-9._]+$').hasMatch(handle) ||
      handle.startsWith('.') ||
      handle.endsWith('.') ||
      handle.contains('..')) {
    return ProfileFieldValidation(
      valid: false,
      normalized: handle,
      errorMessage: 'Handle Instagram tidak valid.',
    );
  }

  return ProfileFieldValidation(valid: true, normalized: handle);
}
