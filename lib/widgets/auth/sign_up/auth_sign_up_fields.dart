import 'package:flutter/material.dart';

import '../../../screens/auth/auth_validators.dart';
import '../../../screens/auth/password/password_strength.dart';
import '../../../services/api_client.dart';
import '../auth_form_widgets.dart';
import '../widgets/password_recommendation_field.dart';

class AuthSignUpFields extends StatelessWidget {
  final TextEditingController nameController;
  final TextEditingController phoneController;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final TextEditingController confirmPasswordController;
  final bool showConfirmPassword;
  final ApiClient? apiClient;
  final VoidCallback onToggleConfirmPassword;
  final VoidCallback? onFieldUpdated, onPhoneTap, onSubmitted;

  const AuthSignUpFields({
    super.key,
    required this.nameController,
    required this.phoneController,
    required this.emailController,
    required this.passwordController,
    required this.confirmPasswordController,
    required this.showConfirmPassword,
    this.apiClient,
    required this.onToggleConfirmPassword,
    this.onFieldUpdated,
    this.onPhoneTap,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: nameController,
          builder: (_, val, __) => AuthUnderlineInput(
            controller: nameController,
            hintText: 'Nama',
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            isValid: val.text.trim().length >= 2,
            onChanged: onFieldUpdated == null ? null : (_) => onFieldUpdated!(),
          ),
        ),
        const SizedBox(height: 10),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: emailController,
          builder: (_, val, __) => AuthUnderlineInput(
            controller: emailController,
            hintText: 'Email',
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            isEmail: true,
            isValid: validateStrictEmail(val.text) == null,
            onChanged: onFieldUpdated == null ? null : (_) => onFieldUpdated!(),
          ),
        ),
        const SizedBox(height: 10),
        PasswordRecommendationField(
          passwordController: passwordController,
          confirmPasswordController: confirmPasswordController,
          onChanged: onFieldUpdated,
          inlineConfirmField: ListenableBuilder(
            listenable: Listenable.merge([passwordController, confirmPasswordController]),
            builder: (_, __) {
              final pwd = passwordController.text;
              final confirm = confirmPasswordController.text;
              final confirmValid = confirm.isNotEmpty && confirm == pwd && PasswordChecklistState.evaluate(pwd).isComplete;
              return AuthUnderlineInput(
                controller: confirmPasswordController,
                hintText: 'Ulangi Password',
                obscureText: !showConfirmPassword,
                isPassword: true,
                compact: true,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.newPassword],
                isValid: confirmValid,
                onChanged: onFieldUpdated == null ? null : (_) => onFieldUpdated!(),
                onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
                suffix: IconButton(
                  onPressed: onToggleConfirmPassword,
                  tooltip: showConfirmPassword ? 'Sembunyikan sandi' : 'Lihat sandi',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 34, height: 38),
                  icon: Icon(showConfirmPassword ? Icons.visibility_off : Icons.visibility, color: const Color(0xFF475569), size: 18),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
