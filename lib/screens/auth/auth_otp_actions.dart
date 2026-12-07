import '../../services/api/api_http_exception.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import 'auth_actions.dart';

String _otpErrorMessage(Object err, {required String area, required String fallback, bool invalidCodeOnClientErr = false}) {
  recordHandledError(area, err);
  if (invalidCodeOnClientErr && err is ApiHttpException && err.statusCode < 500 && err.statusCode != 429) {
    return fallback;
  }
  return extractReadableApiError(err, fallback: fallback);
}

Future<AuthChallengeOutcome> performRequestOtp({
  required AuthSessionService sessionService,
  required String identifier,
  String purpose = 'auto',
}) async {
  try {
    final res = await sessionService.requestOtp(
      identifier: identifier.trim(),
      purpose: purpose,
    );
    return AuthChallengeOutcome(
      otpRequired: true,
      identifier: (res['challenge_id'] ??
          res['identifier'] ??
          res['email'] ??
          identifier.trim()) as String?,
      email: res['email'] as String?,
      devOtpHint: res['dev_otp_hint'] as String?,
      emailAuthEnabled: resolveEmailAuthEnabled(res),
      emailProvider: (res['email_provider'] as String?) ?? 'local_outbox',
    );
  } on ApiHttpException catch (err) {
    return AuthChallengeOutcome(error: _otpErrorMessage(err, area: 'AuthOtpRequest', fallback: 'Gagal mengirim ulang kode verifikasi. Silakan coba lagi.'));
  } on Exception catch (err) {
    return AuthChallengeOutcome(error: _otpErrorMessage(err, area: 'AuthOtpRequest', fallback: 'Gagal mengirim ulang kode verifikasi. Silakan coba lagi.'));
  }
}

Future<String?> performVerifyOtp({
  required AuthSessionService sessionService,
  String? challengeIdentifier,
  required String phone,
  required String email,
  required String otpCode,
}) async {
  try {
    final fallback = email.trim().isNotEmpty ? email.trim() : phone.trim();
    final identifier =
        (challengeIdentifier != null && challengeIdentifier.trim().isNotEmpty)
            ? challengeIdentifier.trim()
            : fallback;
    await sessionService.verifyOtp(identifier: identifier, otpCode: otpCode);
    return null;
  } on ApiHttpException catch (err) {
    return _otpErrorMessage(err, area: 'AuthOtpVerify', fallback: 'Kode verifikasi tidak valid atau sudah kedaluwarsa.', invalidCodeOnClientErr: true);
  } on Exception catch (err) {
    return _otpErrorMessage(err, area: 'AuthOtpVerify', fallback: 'Kode verifikasi tidak valid atau sudah kedaluwarsa.');
  }
}
