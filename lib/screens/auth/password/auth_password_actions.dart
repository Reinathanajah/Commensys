import '../../../services/api/api_http_exception.dart';
import '../../../services/api_client.dart';
import '../../../services/app_error_logger.dart';
import '../../../services/auth_session_service.dart';
import '../auth_magic_link_helper.dart';

String _pwdErr(String area, Object err, String fallback, {bool maskClientAuthErr = false}) {
  recordHandledError(area, err);
  if (maskClientAuthErr && err is ApiHttpException && (err.statusCode == 400 || err.statusCode == 401 || err.statusCode == 403)) {
    return fallback;
  }
  return extractReadableApiError(err, fallback: fallback);
}

class PasswordResetRequestOutcome {
  final String? error;
  final String? challengeId;
  final String? email;
  final String? devOtpHint;
  final String? devResetToken;
  final bool emailAuthEnabled;
  final String emailProvider;

  const PasswordResetRequestOutcome({
    this.error,
    this.challengeId,
    this.email,
    this.devOtpHint,
    this.devResetToken,
    this.emailAuthEnabled = false,
    this.emailProvider = 'local_outbox',
  });
}

class PasswordResetVerifyOutcome {
  final String? error;
  final String? resetToken;

  const PasswordResetVerifyOutcome({this.error, this.resetToken});
}

Future<PasswordResetRequestOutcome> performPasswordResetRequest({
  required AuthSessionService sessionService,
  required String email,
  String? clientOrigin,
}) async {
  try {
    final res = await sessionService.api.requestPasswordReset(
      email: email.trim(),
      clientOrigin: clientOrigin ?? resolveBrowserOriginForMagicLink(),
    );
    return PasswordResetRequestOutcome(
      challengeId: (res['challenge_id'] ?? res['identifier'] ?? res['email'] ?? email.trim()) as String?,
      email: (res['email'] ?? email.trim()) as String?,
      devOtpHint: res['dev_otp_hint'] as String?,
      devResetToken: res['dev_reset_token'] as String?,
      emailAuthEnabled: res['email_auth_enabled'] == true,
      emailProvider: (res['email_provider'] as String?) ?? 'local_outbox',
    );
  } on ApiHttpException catch (err) {
    return PasswordResetRequestOutcome(error: _pwdErr('PwdResetReq', err, 'Gagal meminta kode reset. Silakan coba lagi.'));
  } on Exception catch (err) {
    return PasswordResetRequestOutcome(error: _pwdErr('PwdResetReq', err, 'Gagal meminta kode reset. Silakan coba lagi.'));
  }
}

class PasswordResetTokenValidationOutcome {
  final bool valid;
  final String? email;
  final String? error;

  const PasswordResetTokenValidationOutcome({required this.valid, this.email, this.error});
}

Future<PasswordResetTokenValidationOutcome> performValidateResetToken({
  required AuthSessionService sessionService,
  required String token,
}) async {
  try {
    final res = await sessionService.api.validatePasswordResetToken(token: token);
    if (res['valid'] == true) {
      return PasswordResetTokenValidationOutcome(valid: true, email: res['email'] as String?);
    }
    return const PasswordResetTokenValidationOutcome(
      valid: false,
      error: 'Tautan pemulihan tidak valid atau sudah kedaluwarsa. Minta tautan baru.',
    );
  } on ApiHttpException catch (err) {
    return PasswordResetTokenValidationOutcome(
      valid: false,
      error: _pwdErr('PwdResetValidate', err, 'Tautan pemulihan tidak valid atau sudah kedaluwarsa. Minta tautan baru.'),
    );
  } on Exception catch (err) {
    return PasswordResetTokenValidationOutcome(
      valid: false,
      error: _pwdErr('PwdResetValidate', err, 'Tautan pemulihan tidak valid atau sudah kedaluwarsa. Minta tautan baru.'),
    );
  }
}

Future<String> performFetchPasswordResetStatus({
  required AuthSessionService sessionService,
  required String email,
}) async {
  try {
    final res = await sessionService.api.fetchPasswordResetStatus(email: email);
    return (res['status'] as String?) ?? 'none';
  } on Exception catch (err) {
    recordHandledError('PwdResetStatus', err);
    return 'none';
  }
}

Future<PasswordResetVerifyOutcome> performVerifyResetOtp({
  required AuthSessionService sessionService,
  required String identifier,
  required String otpCode,
}) async {
  try {
    final res = await sessionService.api.verifyPasswordResetOtp(
      identifier: identifier.trim(),
      otpCode: otpCode.trim(),
    );
    final tok = res['reset_token'] as String?;
    if (tok == null || tok.isEmpty) {
      return const PasswordResetVerifyOutcome(error: 'Token reset tidak valid.');
    }
    return PasswordResetVerifyOutcome(resetToken: tok);
  } on ApiHttpException catch (err) {
    return PasswordResetVerifyOutcome(error: _pwdErr('PwdResetOtp', err, 'Kode verifikasi tidak valid atau sudah kedaluwarsa.', maskClientAuthErr: true));
  } on Exception catch (err) {
    return PasswordResetVerifyOutcome(error: _pwdErr('PwdResetOtp', err, 'Kode verifikasi tidak valid atau sudah kedaluwarsa.'));
  }
}

Future<PasswordResetVerifyOutcome> performVerifyCurrentPassword({
  required AuthSessionService sessionService,
  required String currentPassword,
}) async {
  final session = sessionService.currentSession;
  if (session == null || session.accessToken.isEmpty) {
    return const PasswordResetVerifyOutcome(error: 'Sesi login tidak aktif.');
  }
  try {
    final res = await sessionService.api.verifyCurrentPassword(
      authorizationHeader: session.authorizationHeader,
      currentPassword: currentPassword,
    );
    final tok = res['reset_token'] as String?;
    if (tok == null || tok.isEmpty) {
      return const PasswordResetVerifyOutcome(error: 'Verifikasi kata sandi gagal.');
    }
    return PasswordResetVerifyOutcome(resetToken: tok);
  } on ApiHttpException catch (err) {
    return PasswordResetVerifyOutcome(error: _pwdErr('PwdVerifyCur', err, 'Kata sandi saat ini salah.', maskClientAuthErr: true));
  } on Exception catch (err) {
    return PasswordResetVerifyOutcome(error: _pwdErr('PwdVerifyCur', err, 'Kata sandi saat ini salah.'));
  }
}

Future<String?> performCompletePasswordReset({
  required AuthSessionService sessionService,
  required String token,
  required String newPassword,
}) async {
  try {
    await sessionService.api.confirmPasswordReset(
      token: token,
      newPassword: newPassword,
    );
    return null;
  } on ApiHttpException catch (err) {
    return _pwdErr('PwdResetConfirm', err, 'Gagal memperbarui kata sandi. Silakan coba lagi.');
  } on Exception catch (err) {
    return _pwdErr('PwdResetConfirm', err, 'Gagal memperbarui kata sandi. Silakan coba lagi.');
  }
}
