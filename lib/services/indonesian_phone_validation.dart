import 'profile_validation.dart';

final _idPhoneCharsRe = RegExp(r'^[0-9+\- ().]+$');
final _digitsOnlyRe = RegExp(r'^[1-9][0-9]*$');

/// Sanitizes and enforces mandatory Indonesia (+62) phone prefixes and bounds.
ProfileFieldValidation validateIndonesianPhoneInput(
  String raw, {
  bool minTestRelaxed = false,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const ProfileFieldValidation(valid: false, normalized: '', errorMessage: 'Nomor telepon wajib diisi (+62).');
  }
  if (!_idPhoneCharsRe.hasMatch(trimmed)) {
    return const ProfileFieldValidation(valid: false, normalized: '', errorMessage: 'Nomor telepon mengandung karakter tidak aman.');
  }
  final compact = trimmed.replaceAll(RegExp(r'[ \-().]'), '');
  String subscriber;
  if (compact.startsWith('+62')) {
    subscriber = compact.substring(3).replaceFirst(RegExp(r'^0+'), '');
  } else if (compact.startsWith('+')) {
    return const ProfileFieldValidation(valid: false, normalized: '', errorMessage: 'Nomor telepon wajib kode negara Indonesia (+62).');
  } else if (compact.startsWith('62')) {
    subscriber = compact.substring(2).replaceFirst(RegExp(r'^0+'), '');
  } else if (compact.startsWith('0')) {
    subscriber = compact.substring(1).replaceFirst(RegExp(r'^0+'), '');
  } else if (compact.startsWith('8')) {
    subscriber = compact;
  } else {
    return const ProfileFieldValidation(valid: false, normalized: '', errorMessage: 'Nomor telepon wajib awalan Indonesia (+62 atau 08).');
  }
  if (subscriber.isEmpty) {
    return const ProfileFieldValidation(valid: false, normalized: '', errorMessage: 'Nomor telepon wajib diisi setelah +62.');
  }
  final minDigits = minTestRelaxed ? 5 : 7;
  if (!_digitsOnlyRe.hasMatch(subscriber) || subscriber.length < minDigits || subscriber.length > 13) {
    return const ProfileFieldValidation(valid: false, normalized: '', errorMessage: 'Nomor telepon Indonesia harus 7-13 digit setelah +62.');
  }
  return ProfileFieldValidation(valid: true, normalized: '+62$subscriber');
}

String normalizeIndonesianPhone(String raw, {bool allowShort = false}) {
  final res = validateIndonesianPhoneInput(raw, minTestRelaxed: allowShort);
  return res.valid ? res.normalized : raw.trim();
}

String prefillIndonesiaPhone(String? existing) {
  final raw = (existing ?? '').trim();
  if (raw.isEmpty || raw == '+62' || raw == '+') return '+62';
  final res = validateIndonesianPhoneInput(raw, minTestRelaxed: true);
  if (res.valid) return res.normalized;
  if (!_idPhoneCharsRe.hasMatch(raw)) return '+62';
  final compact = raw.replaceAll(RegExp(r'[ \-().]'), '');
  if (compact.startsWith('+62')) return compact;
  if (compact.startsWith('62')) return '+$compact';
  if (compact.startsWith('0')) return '+62${compact.substring(1)}';
  return compact.startsWith('8') ? '+62$compact' : '+62';
}
