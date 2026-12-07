import 'package:flutter/services.dart';

import '../auth_input_security.dart';
import '../auth_screen_controller.dart';
import '../auth_validators.dart';
import 'auth_password_actions.dart';
import 'password_strength.dart';

extension AuthPasswordControllerExt on AuthScreenController {
  Future<void> handleRequestPasswordReset({String? overrideEmail}) async {
    if (isSubmitting) return;
    final rawEmail = (overrideEmail ?? controllers.email.text).trim();
    final err = validateStrictEmail(rawEmail);
    if (err != null) return mutate(() => errorMessage = err);
    if (AuthInputSecurity.hasUnsafePayload(rawEmail)) return mutate(() => errorMessage = 'Input email mengandung pola tidak valid.');
    controllers.email.text = rawEmail;
    if (authSession == null) {
      mutate(() { otpCode = ''; isOtpVerified = false; otpPurpose = 'reset'; devResetToken = 'local-preview-reset-token'; emailAuthEnabled = false; emailProvider = 'local_outbox'; });
      return onSwitchToStep(3);
    }
    mutate(() { errorMessage = null; statusMessage = null; isSubmitting = true; });
    final outcome = await performPasswordResetRequest(sessionService: authSession!, email: rawEmail);
    if (isDisposed) return;
    mutate(() => isSubmitting = false);
    if (outcome.error != null) return mutate(() => errorMessage = outcome.error);
    mutate(() {
      otpCode = ''; isOtpVerified = false; otpPurpose = 'reset';
      otpChallengeIdentifier = outcome.challengeId; devOtpHint = outcome.devOtpHint;
      devResetToken = outcome.devResetToken;
      emailAuthEnabled = outcome.emailAuthEnabled; emailProvider = outcome.emailProvider;
    });
    startResetStatusPolling(rawEmail);
    onSwitchToStep(3);
  }

  void handleOpenDevMagicResetLink() {
    final tok = (devResetToken ?? '').trim();
    if (tok.isEmpty) return;
    stopResetStatusPolling();
    mutate(() {
      passwordResetToken = tok;
      errorMessage = null;
    });
    onSwitchToStep(6);
  }

  Future<void> validateInitialResetToken() async {
    final tok = (passwordResetToken ?? '').trim();
    if (tok.isEmpty || authSession == null) return;
    mutate(() { errorMessage = null; isSubmitting = true; });
    final outcome = await performValidateResetToken(sessionService: authSession!, token: tok);
    if (isDisposed) return;
    mutate(() => isSubmitting = false);
    if (!outcome.valid) {
      mutate(() {
        passwordResetToken = null;
        errorMessage = outcome.error ?? 'Tautan pemulihan tidak valid atau sudah kedaluwarsa. Minta tautan baru.';
      });
      onSwitchToStep(5);
      return;
    }
    if (outcome.email != null && outcome.email!.isNotEmpty && controllers.email.text.trim().isEmpty) {
      controllers.email.text = outcome.email!;
    }
  }

  Future<void> verifyResetOtpFlow() async {
    stopResetStatusPolling();
    if (authSession == null) {
      mutate(() { isOtpVerified = true; passwordResetToken = 'local-preview-reset-token'; });
      return onSwitchToStep(6);
    }
    final identifier = (otpChallengeIdentifier?.isNotEmpty == true) ? otpChallengeIdentifier! : controllers.email.text.trim();
    mutate(() => isSubmitting = true);
    final outcome = await performVerifyResetOtp(sessionService: authSession!, identifier: identifier, otpCode: otpCode);
    if (isDisposed) return;
    mutate(() => isSubmitting = false);
    if (outcome.error != null) return mutate(() { otpCode = ''; isOtpVerified = false; errorMessage = outcome.error; });
    mutate(() { isOtpVerified = true; passwordResetToken = outcome.resetToken; errorMessage = null; });
    onSwitchToStep(6);
  }

  Future<void> handleVerifyCurrentPassword() async {
    if (isSubmitting) return;
    final curPwd = controllers.password.text;
    if (curPwd.isEmpty) return mutate(() => errorMessage = 'Masukkan kata sandi lama Anda.');
    if (AuthInputSecurity.hasUnsafePayload(curPwd, isPassword: true)) return mutate(() => errorMessage = 'Kata sandi mengandung karakter kontrol tidak valid.');
    if (authSession == null) {
      mutate(() { cameFromVerifyCurrent = true; passwordResetToken = 'local-preview-reset-token'; controllers.password.clear(); errorMessage = null; });
      return onSwitchToStep(6);
    }
    mutate(() { errorMessage = null; isSubmitting = true; });
    final outcome = await performVerifyCurrentPassword(sessionService: authSession!, currentPassword: curPwd);
    if (isDisposed) return;
    mutate(() => isSubmitting = false);
    if (outcome.error != null) return mutate(() => errorMessage = outcome.error);
    mutate(() { cameFromVerifyCurrent = true; passwordResetToken = outcome.resetToken; controllers.password.clear(); errorMessage = null; });
    onSwitchToStep(6);
  }

  Future<void> handleCompletePasswordReset() async {
    if (isSubmitting) return;
    final newPwd = controllers.password.text, confirmPwd = controllers.confirmPassword.text;
    if (!PasswordChecklistState.evaluate(newPwd).isComplete) return mutate(() => errorMessage = 'Password wajib memenuhi semua 4 kriteria.');
    if (newPwd != confirmPwd) return mutate(() => errorMessage = 'Konfirmasi password tidak cocok.');
    if (AuthInputSecurity.hasUnsafePayload(newPwd, isPassword: true)) return mutate(() => errorMessage = 'Kata sandi mengandung karakter kontrol tidak valid.');
    final activeSession = authSession?.currentSession;
    final prefillId = activeSession?.username.isNotEmpty == true ? activeSession!.username : (activeSession?.email ?? controllers.email.text.trim());
    if (authSession != null) {
      mutate(() { errorMessage = null; isSubmitting = true; });
      final err = await performCompletePasswordReset(sessionService: authSession!, token: passwordResetToken ?? '', newPassword: newPwd);
      if (isDisposed) return;
      mutate(() => isSubmitting = false);
      if (err != null) return mutate(() => errorMessage = err);
      if (activeSession != null) await authSession!.clearLocalSessionAfterPasswordChange();
      if (isDisposed) return;
    }
    TextInput.finishAutofillContext();
    mutate(() {
      if (controllers.username.text.trim().isEmpty && prefillId.isNotEmpty) controllers.username.text = prefillId;
      cameFromVerifyCurrent = false;
      scrubSensitiveOnStepSwitch(preserveStatus: true);
      otpPurpose = 'register';
      statusMessage = 'Password has been changed';
    });
    onSwitchToStep(1);
  }
}
