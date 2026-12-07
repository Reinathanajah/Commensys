import 'dart:async';
import 'dart:convert';

import '../../services/api/api_http_exception.dart';
import '../../services/app_config.dart';
import '../../services/app_error_logger.dart';
import '../../services/profile_validation.dart';

final RegExp strictEmailRegex = RegExp(
  r'^[a-zA-Z0-9](?:[a-zA-Z0-9._%+-]{0,62}[a-zA-Z0-9])?@'
  r'(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,24}$',
);

String? validateStrictEmail(String email) {
  final clean = email.trim();
  if (clean.isEmpty) {
    return 'Alamat email wajib diisi.';
  }
  if (clean.length > 254 || clean.contains('..') || !strictEmailRegex.hasMatch(clean)) {
    return 'Format alamat email tidak valid.';
  }
  return null;
}

String? validateSignInInputs(String username, String password) {
  if (username.trim().isEmpty || password.trim().isEmpty) {
    return 'Nama pengguna atau kata sandi tidak valid.';
  }
  return null;
}

String? validateSignUpInputs({
  required String username,
  String phone = '',
  required String email,
  required String password,
  required String confirmPassword,
}) {
  if (username.trim().isEmpty || email.trim().isEmpty) {
    return 'Nama dan email wajib diisi.';
  }
  final cleanPhone = phone.trim();
  if (cleanPhone.isNotEmpty && cleanPhone != '+62') {
    final phoneRes = validateIndonesianPhoneInput(cleanPhone, minTestRelaxed: true);
    if (!phoneRes.valid) return phoneRes.errorMessage;
  }
  final emailErr = validateStrictEmail(email);
  if (emailErr != null) return emailErr;
  if (password.length < 8) return 'Password minimal 8 karakter.';
  if (!RegExp(r'[A-Z]').hasMatch(password)) {
    return 'Password harus mengandung huruf besar.';
  }
  if (!RegExp(r'\d').hasMatch(password)) {
    return 'Password harus mengandung angka.';
  }
  if (!RegExp(
    r'[!@#$%^&*(),.?":{}|<>_\-\[\]\\/+=~`;\x27]',
  ).hasMatch(password)) {
    return 'Password harus mengandung simbol.';
  }
  if (password != confirmPassword) return 'Konfirmasi password tidak cocok.';
  return null;
}

bool resolveEmailAuthEnabled(Map<String, dynamic> res) {
  final provider = (res['email_provider'] ?? '').toString();
  if (provider == 'resend') return true;
  if (provider == 'local_outbox' || provider == 'resend_local_fallback') return false;
  return res['email_auth_enabled'] == true;
}

String formatAuthSignUpApiError(Object err) {
  if (err is TimeoutException || isRetryableNetworkError(err)) {
    return 'Pendaftaran gagal. Server backend (${AppConfig.baseUrl}) tidak terhubung atau lambat merespons.';
  }
  if (err is ApiHttpException) {
    final detail = _extractApiDetail(err.responseBody);
    if (err.statusCode == 409) {
      final low = detail.toLowerCase();
      if (low.contains('email')) return 'Pendaftaran gagal. Email sudah terdaftar.';
      if (low.contains('phone')) return 'Pendaftaran gagal. Nomor telepon sudah terdaftar.';
      if (low.contains('username')) return 'Pendaftaran gagal. Username sudah terdaftar.';
      return 'Pendaftaran gagal. Akun sudah terdaftar.';
    }
    if (detail.isNotEmpty) return 'Pendaftaran gagal. $detail';
  }
  return 'Pendaftaran gagal. Periksa kembali data Anda.';
}

String _extractApiDetail(String rawBody) {
  try {
    final parsed = jsonDecode(rawBody);
    if (parsed is Map<String, dynamic>) {
      final d = parsed['detail'];
      if (d is String && d.trim().isNotEmpty) return d.trim();
      if (d is List && d.isNotEmpty) {
        final first = d.first;
        if (first is Map && first['msg'] != null) return first['msg'].toString().replaceFirst('Value error, ', '').trim();
      }
    }
  } on FormatException catch (err) {
    ignoreExpectedCleanup('AuthApiDetail', err);
  }
  return '';
}
