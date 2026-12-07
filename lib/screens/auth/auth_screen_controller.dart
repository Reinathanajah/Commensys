import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../services/auth_session_service.dart';
import 'auth_actions.dart';
import 'auth_form_switcher.dart';
import 'password/auth_password_actions.dart';

export 'auth_otp_controller_ext.dart';
export 'password/auth_password_controller_ext.dart';

class AuthScreenController extends ChangeNotifier {
  final AuthSessionService? authSession;
  final VoidCallback onAuthenticated;
  final ValueChanged<int> onSwitchToStep;

  final AuthFormControllers controllers = AuthFormControllers();
  bool isSubmitting = false;
  bool loginWithEmailOtp;
  String otpCode = '';
  bool isOtpVerified = false;
  String? otpChallengeIdentifier;
  String otpPurpose = 'register';
  String? devOtpHint;
  String? devResetToken;
  bool emailAuthEnabled = false;
  String emailProvider = 'local_outbox';
  String? passwordResetToken;
  String? errorMessage;
  String? statusMessage;
  bool cameFromVerifyCurrent = false;
  bool isDisposed = false;
  Timer? _resetStatusPollTimer;
  int _resetPollTicks = 0;

  AuthScreenController({
    required this.authSession,
    required this.onAuthenticated,
    required this.onSwitchToStep,
    required this.loginWithEmailOtp,
  });

  void stopResetStatusPolling() {
    _resetStatusPollTimer?.cancel();
    _resetStatusPollTimer = null;
    _resetPollTicks = 0;
  }

  void startResetStatusPolling(String email) {
    stopResetStatusPolling();
    if (authSession == null || !emailAuthEnabled || email.trim().isEmpty) return;
    final cleanEmail = email.trim();
    _resetStatusPollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (isDisposed || otpPurpose != 'reset' || _resetPollTicks >= 25) {
        stopResetStatusPolling();
        return;
      }
      _resetPollTicks += 1;
      final status = await performFetchPasswordResetStatus(
        sessionService: authSession!,
        email: cleanEmail,
      );
      if (isDisposed) return;
      if (status == 'completed') {
        stopResetStatusPolling();
        mutate(() {
          if (controllers.username.text.trim().isEmpty) controllers.username.text = cleanEmail;
          scrubSensitiveOnStepSwitch(preserveStatus: true);
          otpPurpose = 'register';
          statusMessage = 'Password has been changed';
        });
        onSwitchToStep(1);
      }
    });
  }

  void mutate(VoidCallback fn) {
    if (isDisposed) return;
    fn();
    notifyListeners();
  }

  /// Scrubs sensitive password, OTP, and reset buffers on step transitions.
  void scrubSensitiveOnStepSwitch({bool preserveStatus = false, bool clearBarePhonePrefix = false}) {
    stopResetStatusPolling();
    controllers.password.clear();
    controllers.confirmPassword.clear();
    if (clearBarePhonePrefix && controllers.phone.text.trim() == '+62') controllers.phone.clear();
    otpCode = '';
    isOtpVerified = false;
    otpChallengeIdentifier = null;
    devOtpHint = null;
    devResetToken = null;
    passwordResetToken = null;
    errorMessage = null;
    if (!preserveStatus) statusMessage = null;
  }

  Future<void> handleSignIn() async {
    if (isSubmitting) return;
    final err = validateSignInInputs(controllers.username.text, controllers.password.text);
    if (err != null) return mutate(() => errorMessage = err);
    if (authSession == null) return onAuthenticated();
    mutate(() {
      errorMessage = null;
      statusMessage = null;
      isSubmitting = true;
    });
    final outcome = await performSignInWithOtpSupport(
      sessionService: authSession!,
      username: controllers.username.text,
      password: controllers.password.text,
      phone: controllers.phone.text,
      requireOtp: loginWithEmailOtp,
    );
    if (isDisposed) return;
    mutate(() => isSubmitting = false);
    if (outcome.error != null) return mutate(() => errorMessage = outcome.error);
    if (outcome.otpRequired) {
      TextInput.finishAutofillContext();
      mutate(() {
        otpCode = ''; isOtpVerified = false; otpPurpose = 'login';
        otpChallengeIdentifier = outcome.identifier; devOtpHint = outcome.devOtpHint;
        emailAuthEnabled = outcome.emailAuthEnabled; emailProvider = outcome.emailProvider;
        if (outcome.email != null && outcome.email!.isNotEmpty) controllers.email.text = outcome.email!;
      });
      onSwitchToStep(3);
      return;
    }
    TextInput.finishAutofillContext();
    onAuthenticated();
  }

  Future<void> handleSignUp() async {
    if (isSubmitting) return;
    final err = validateSignUpInputs(
      username: controllers.name.text,
      phone: controllers.signUpPhone.text,
      email: controllers.email.text,
      password: controllers.password.text,
      confirmPassword: controllers.confirmPassword.text,
    );
    if (err != null) return mutate(() => errorMessage = err);
    if (authSession == null) { TextInput.finishAutofillContext(); return onSwitchToStep(3); }
    mutate(() { errorMessage = null; statusMessage = null; isSubmitting = true; });
    final outcome = await performSignUpWithMeta(
      sessionService: authSession!,
      username: controllers.name.text,
      phone: controllers.signUpPhone.text,
      email: controllers.email.text,
      password: controllers.password.text,
    );
    if (isDisposed) return;
    mutate(() => isSubmitting = false);
    if (outcome.error != null) return mutate(() => errorMessage = outcome.error);
    TextInput.finishAutofillContext();
    mutate(() {
      otpCode = ''; isOtpVerified = false; otpPurpose = 'register';
      otpChallengeIdentifier = outcome.identifier; devOtpHint = outcome.devOtpHint;
      emailAuthEnabled = outcome.emailAuthEnabled; emailProvider = outcome.emailProvider;
    });
    onSwitchToStep(3);
  }

  @override
  void dispose() {
    isDisposed = true;
    stopResetStatusPolling();
    controllers.dispose();
    super.dispose();
  }
}
