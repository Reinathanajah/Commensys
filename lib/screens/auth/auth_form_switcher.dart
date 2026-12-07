import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../widgets/auth/auth_otp_view.dart';
import '../../widgets/auth/auth_sign_in_view.dart';
import '../../widgets/auth/auth_sign_up_view.dart';
import 'auth_welcome_view.dart';
import 'password/auth_choose_new_password_view.dart';
import 'password/auth_forgot_password_view.dart';
import 'password/auth_verify_current_password_view.dart';

class AuthFormControllers {
  final username = TextEditingController();
  final name = TextEditingController();
  final phone = TextEditingController();
  final signUpPhone = TextEditingController();
  final password = TextEditingController();
  final email = TextEditingController();
  final confirmPassword = TextEditingController();

  void applyPreset(TestAccountPreset preset) {
    username.text = preset.username;
    phone.text = preset.phone;
    password.text = preset.password;
    email.text = preset.email;
  }

  void dispose() {
    username.dispose();
    name.dispose();
    phone.dispose();
    signUpPhone.dispose();
    password.dispose();
    email.dispose();
    confirmPassword.dispose();
  }
}

Widget buildAuthStepForm({
  required int stepIndex,
  required AuthFormControllers controllers,
  required String? errorMessage,
  String? statusMessage,
  required bool isSubmitting,
  required String otpCode,
  required bool isOtpVerified,
  bool isEmailAuthEnabled = false,
  String? devOtpHint,
  String? devResetToken,
  VoidCallback? onOpenDevMagicResetLink,
  String otpPurpose = 'register',
  String? resetToken,
  ApiClient? apiClient,
  required AnimationController cursorBlinkController,
  required VoidCallback onSignIn,
  required VoidCallback onSignUp,
  required VoidCallback onSwitchToSignUp,
  required VoidCallback onSwitchToSignIn,
  VoidCallback? onForgotPassword,
  VoidCallback? onRequestPasswordReset,
  VoidCallback? onVerifyCurrentPassword,
  VoidCallback? onBackFromVerifyCurrent,
  VoidCallback? onBackToVerifyCurrent,
  bool cameFromVerifyCurrent = false,
  VoidCallback? onCompletePasswordReset,
  VoidCallback? onBackToWelcome,
  required ValueChanged<TestAccountPreset> onSelectPreset,
  List<TestAccountPreset>? presets,
  bool loginWithEmailOtp = false,
  ValueChanged<bool>? onToggleEmailOtp,
  required ValueChanged<String> onOtpDigit,
  required VoidCallback onOtpBackspace,
  required VoidCallback onResendOtp,
}) {
  final Widget stepView = switch (stepIndex) {
    1 => AuthSignInView(
      usernameController: controllers.username, phoneController: controllers.phone, passwordController: controllers.password,
      errorMessage: errorMessage, statusMessage: statusMessage, isLoading: isSubmitting,
      onSignIn: onSignIn, onSwitchToSignUp: onSwitchToSignUp, onForgotPassword: onForgotPassword,
      onBackToWelcome: onBackToWelcome, onSelectPreset: onSelectPreset, presets: presets,
      loginWithEmailOtp: loginWithEmailOtp, onToggleEmailOtp: onToggleEmailOtp,
    ),
    2 => AuthSignUpView(
      nameController: controllers.name, phoneController: controllers.signUpPhone, emailController: controllers.email,
      passwordController: controllers.password, confirmPasswordController: controllers.confirmPassword,
      errorMessage: errorMessage, isLoading: isSubmitting, apiClient: apiClient,
      onSignUp: onSignUp, onSwitchToSignIn: onSwitchToSignIn, onBackToWelcome: onBackToWelcome,
    ),
    3 => AuthOtpView(
      email: controllers.email.text, otpCode: otpCode, isOtpVerified: isOtpVerified,
      errorMessage: errorMessage, isEmailAuthEnabled: isEmailAuthEnabled, devOtpHint: devOtpHint,
      devResetToken: devResetToken, onOpenDevMagicResetLink: onOpenDevMagicResetLink,
      isResetFlow: otpPurpose == 'reset', cursorBlinkAnimation: cursorBlinkController,
      onOtpDigit: onOtpDigit, onOtpBackspace: onOtpBackspace, onResendOtp: onResendOtp,
      onBackToSignIn: switch (otpPurpose) { 'reset' => onForgotPassword ?? onSwitchToSignIn, 'register' => onSwitchToSignUp, _ => onSwitchToSignIn },
    ),
    4 => AuthWelcomeView(onLogin: onSwitchToSignIn, onRegister: onSwitchToSignUp),
    5 => AuthForgotPasswordView(
      emailController: controllers.email, errorMessage: errorMessage, isLoading: isSubmitting,
      onSubmit: onRequestPasswordReset ?? () {},
      onBackToSignIn: cameFromVerifyCurrent ? (onBackToVerifyCurrent ?? onSwitchToSignIn) : onSwitchToSignIn,
    ),
    6 => AuthChooseNewPasswordView(
      passwordController: controllers.password, confirmPasswordController: controllers.confirmPassword,
      errorMessage: errorMessage, isLoading: isSubmitting, apiClient: apiClient, resetToken: resetToken,
      email: controllers.email.text, onDone: onCompletePasswordReset ?? () {},
      onBackToSignIn: cameFromVerifyCurrent ? (onBackToVerifyCurrent ?? onSwitchToSignIn) : onSwitchToSignIn,
    ),
    7 => AuthVerifyCurrentPasswordView(
      currentPasswordController: controllers.password, errorMessage: errorMessage, isLoading: isSubmitting,
      onVerify: onVerifyCurrentPassword ?? () {},
      onForgotPassword: onForgotPassword ?? () {},
      onBack: onBackFromVerifyCurrent ?? onSwitchToSignIn,
    ),
    _ => const SizedBox.shrink(),
  };
  return KeyedSubtree(key: ValueKey<int>(stepIndex), child: stepView);
}
