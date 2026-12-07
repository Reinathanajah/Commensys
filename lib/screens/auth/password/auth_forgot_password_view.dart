import 'package:flutter/material.dart';

import '../../../widgets/auth/auth_form_widgets.dart';
import '../../../widgets/auth/widgets/auth_card_shell.dart';
import '../auth_validators.dart';

/// Controlled Forgot Password email entry screen modeled on Kalceria state flow
/// and Commensys 60% 4.jpeg + 40% 3.jpeg textured card UI.
class AuthForgotPasswordView extends StatelessWidget {
  final TextEditingController emailController;
  final String? errorMessage;
  final bool isLoading;
  final VoidCallback onSubmit;
  final VoidCallback onBackToSignIn;

  const AuthForgotPasswordView({
    super.key,
    required this.emailController,
    this.errorMessage,
    this.isLoading = false,
    required this.onSubmit,
    required this.onBackToSignIn,
  });

  @override
  Widget build(BuildContext context) {
    return AuthFormCard(
      title: 'Forgot Password',
      subtitle: 'Masukkan email terdaftar untuk menerima tautan pemulihan kata sandi (berlaku 1 menit).',
      onBack: onBackToSignIn,
      child: AutofillGroup(
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: emailController,
          builder: (_, val, __) {
            final emailValid = validateStrictEmail(val.text) == null;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AuthUnderlineInput(
                  controller: emailController,
                  hintText: 'Email Address',
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.email],
                  isEmail: true,
                  isValid: emailValid,
                  onSubmitted: (emailValid && !isLoading) ? (_) => onSubmit() : null,
                ),
                if (errorMessage != null && errorMessage!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  AuthErrorNotice(message: errorMessage!),
                ],
                const SizedBox(height: 16),
                AuthActionButton(
                  label: isLoading ? 'Mengirim...' : 'Kirim Link Reset',
                  enabled: emailValid && !isLoading,
                  onPressed: onSubmit,
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: onBackToSignIn,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size(44, 44),
                  ),
                  child: const Text('Kembali ke Sign in', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
