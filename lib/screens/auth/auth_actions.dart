import 'dart:async';

import '../../services/api/api_http_exception.dart';
import '../../services/app_config.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/profile_validation.dart';
import 'auth_validators.dart';

export 'auth_otp_actions.dart';
export 'auth_validators.dart';

class AuthChallengeOutcome {
  final String? error;
  final bool otpRequired;
  final String? identifier;
  final String? email;
  final String? devOtpHint;
  final bool emailAuthEnabled;
  final String emailProvider;

  const AuthChallengeOutcome({
    this.error,
    this.otpRequired = false,
    this.identifier,
    this.email,
    this.devOtpHint,
    this.emailAuthEnabled = false,
    this.emailProvider = 'local_outbox',
  });
}

Future<AuthChallengeOutcome> performSignInWithOtpSupport({
  required AuthSessionService sessionService,
  required String username,
  required String password,
  required String phone,
  bool requireOtp = false,
}) async {
  try {
    final cleanPhone = phone.trim();
    final res = await sessionService.signInRaw(
      username: username.trim(),
      password: password,
      phone: (cleanPhone.isEmpty || cleanPhone == '+62') ? null : cleanPhone,
      requireOtp: requireOtp,
      otpChannel: requireOtp ? 'email' : null,
    );
    if (res['otp_required'] == true) {
      return AuthChallengeOutcome(
        otpRequired: true,
        identifier: (res['challenge_id'] ?? res['identifier'] ?? res['email'] ?? username.trim()) as String?,
        email: res['email'] as String?,
        devOtpHint: res['dev_otp_hint'] as String?,
        emailAuthEnabled: resolveEmailAuthEnabled(res),
        emailProvider: (res['email_provider'] as String?) ?? 'local_outbox',
      );
    }
    return const AuthChallengeOutcome();
  } on ApiHttpException catch (err) {
    if (err.statusCode == 429) {
      return const AuthChallengeOutcome(error: 'Login gagal. Terlalu banyak percobaan masuk, coba beberapa saat lagi.');
    }
    if (err.statusCode >= 500) {
      return AuthChallengeOutcome(error: 'Login gagal. Server backend (${AppConfig.baseUrl}) sedang bermasalah (${err.statusCode}).');
    }
    return const AuthChallengeOutcome(error: 'Login gagal. Periksa kembali akun dan kata sandi Anda.');
  } on TimeoutException catch (err) {
    recordHandledError('AuthSignIn', err);
    return AuthChallengeOutcome(error: 'Login gagal. Koneksi ke server backend (${AppConfig.baseUrl}) habis waktu.');
  } on Exception catch (err) {
    recordHandledError('AuthSignIn', err);
    if (isRetryableNetworkError(err)) {
      return AuthChallengeOutcome(error: 'Login gagal. Tidak dapat terhubung ke server backend (${AppConfig.baseUrl}).');
    }
    return const AuthChallengeOutcome(error: 'Login gagal. Periksa kembali akun dan kata sandi Anda.');
  }
}

Future<AuthChallengeOutcome> performSignUpWithMeta({
  required AuthSessionService sessionService,
  required String username,
  String phone = '',
  required String email,
  required String password,
}) async {
  final trimmedPhone = phone.trim();
  final cleanPhone = (trimmedPhone.isEmpty || trimmedPhone == '+62')
      ? ''
      : normalizeIndonesianPhone(trimmedPhone, allowShort: true);
  try {
    final res = await sessionService.register(
      username: username.trim(),
      phone: cleanPhone,
      email: email.trim(),
      password: password,
    );
    return AuthChallengeOutcome(
      otpRequired: true,
      identifier: (res['identifier'] ?? res['email'] ?? email.trim()) as String?,
      email: (res['email'] ?? email.trim()) as String?,
      devOtpHint: res['dev_otp_hint'] as String?,
      emailAuthEnabled: resolveEmailAuthEnabled(res),
      emailProvider: (res['email_provider'] as String?) ?? 'local_outbox',
    );
  } on ApiHttpException catch (err) {
    recordHandledError('AuthSignUp', err);
    return AuthChallengeOutcome(error: formatAuthSignUpApiError(err));
  } on Exception catch (err) {
    recordHandledError('AuthSignUp', err);
    return AuthChallengeOutcome(error: formatAuthSignUpApiError(err));
  }
}
