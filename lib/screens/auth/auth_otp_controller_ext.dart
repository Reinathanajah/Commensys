import 'auth_actions.dart';
import 'auth_screen_controller.dart';

extension AuthOtpControllerExt on AuthScreenController {
  void handleOtpDigit(String char) {
    if (isOtpVerified || isSubmitting) return;
    if (char == 'auto') {
      final hint = devOtpHint;
      if (hint != null &&
          hint.length == 6 &&
          RegExp(r'^\d{6}$').hasMatch(hint)) {
        mutate(() => otpCode = hint);
        verifyOtpSuccess();
      } else {
        mutate(
          () => errorMessage =
              'Masukkan 6 digit kode OTP yang dikirim ke email Anda.',
        );
      }
      return;
    }
    if (char.length == 1 &&
        RegExp(r'\d').hasMatch(char) &&
        otpCode.length < 6) {
      mutate(() => otpCode += char);
      if (otpCode.length == 6) verifyOtpSuccess();
    }
  }

  Future<void> handleResendOtp() async {
    if (isSubmitting) return;
    if (otpPurpose == 'reset') {
      await handleRequestPasswordReset(overrideEmail: controllers.email.text);
      return;
    }
    final activePhone = otpPurpose == 'register'
        ? controllers.signUpPhone.text.trim()
        : controllers.phone.text.trim();
    final fallbackId = controllers.email.text.trim().isNotEmpty
        ? controllers.email.text.trim()
        : (activePhone.isNotEmpty ? activePhone : controllers.username.text.trim());
    final identifier =
        (otpChallengeIdentifier != null && otpChallengeIdentifier!.isNotEmpty)
        ? otpChallengeIdentifier!
        : fallbackId;
    if (authSession == null || identifier.isEmpty) {
      return mutate(
        () => errorMessage =
            'Identifier email belum tersedia untuk mengirim ulang OTP.',
      );
    }
    mutate(() {
      isSubmitting = true;
      errorMessage = null;
    });
    final outcome = await performRequestOtp(
      sessionService: authSession!,
      identifier: identifier,
      purpose: otpPurpose,
    );
    if (isDisposed) return;
    mutate(() {
      isSubmitting = false;
      otpCode = '';
      isOtpVerified = false;
      if (outcome.error != null) {
        errorMessage = outcome.error;
      } else {
        otpChallengeIdentifier = outcome.identifier ?? identifier;
        devOtpHint = outcome.devOtpHint;
        emailAuthEnabled = outcome.emailAuthEnabled;
        emailProvider = outcome.emailProvider;
        errorMessage = null;
      }
    });
  }

  Future<void> verifyOtpSuccess() async {
    if (otpPurpose == 'reset') {
      await verifyResetOtpFlow();
      return;
    }
    if (authSession == null) {
      mutate(() => isOtpVerified = true);
      Future.delayed(const Duration(milliseconds: 250), () {
        if (!isDisposed) onAuthenticated();
      });
      return;
    }
    mutate(() => isSubmitting = true);
    final err = await performVerifyOtp(
      sessionService: authSession!,
      challengeIdentifier: otpChallengeIdentifier,
      phone: otpPurpose == 'register' ? controllers.signUpPhone.text : controllers.phone.text,
      email: controllers.email.text,
      otpCode: otpCode,
    );
    if (isDisposed) return;
    mutate(() => isSubmitting = false);
    if (err != null) {
      mutate(() {
        otpCode = '';
        isOtpVerified = false;
        errorMessage = err;
      });
    } else {
      mutate(() => isOtpVerified = true);
      onAuthenticated();
    }
  }
}
