import 'package:flutter/material.dart';

import '../../../services/api_client.dart';
import '../../../widgets/auth/auth_form_widgets.dart';
import '../../../widgets/auth/widgets/auth_card_shell.dart';
import '../../../widgets/auth/widgets/password_recommendation_field.dart';
import 'password_strength.dart';

/// Reset password view translating ChooseNewPasswordStep state flow into Commensys UI.
class AuthChooseNewPasswordView extends StatefulWidget {
  final TextEditingController passwordController;
  final TextEditingController confirmPasswordController;
  final String? errorMessage;
  final bool isLoading;
  final ApiClient? apiClient;
  final String? resetToken;
  final String? email;
  final VoidCallback onDone;
  final VoidCallback onBackToSignIn;

  const AuthChooseNewPasswordView({
    super.key,
    required this.passwordController,
    required this.confirmPasswordController,
    this.errorMessage,
    this.isLoading = false,
    this.apiClient,
    this.resetToken,
    this.email,
    required this.onDone,
    required this.onBackToSignIn,
  });

  @override
  State<AuthChooseNewPasswordView> createState() =>
      _AuthChooseNewPasswordViewState();
}

class _AuthChooseNewPasswordViewState extends State<AuthChooseNewPasswordView> {
  bool _showConfirm = false;

  @override
  Widget build(BuildContext context) {
    return AuthFormCard(
      title: 'Change Password',
      subtitle: 'Buat sandi baru yang kuat.',
      onBack: widget.onBackToSignIn,
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PasswordRecommendationField(
              passwordController: widget.passwordController,
              confirmPasswordController: widget.confirmPasswordController,
              hintText: 'New Password',
            ),
            const SizedBox(height: 10),
            ListenableBuilder(
              listenable: Listenable.merge([widget.passwordController, widget.confirmPasswordController]),
              builder: (_, __) {
                final pwd = widget.passwordController.text;
                final confirm = widget.confirmPasswordController.text;
                final matches = PasswordChecklistState.evaluate(pwd).isComplete && confirm.isNotEmpty && pwd == confirm;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AuthUnderlineInput(
                      controller: widget.confirmPasswordController,
                      hintText: 'Confirm Password',
                      obscureText: !_showConfirm,
                      isPassword: true,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.newPassword],
                      isValid: matches,
                      onSubmitted: (matches && !widget.isLoading) ? (_) => widget.onDone() : null,
                      suffix: IconButton(
                        onPressed: () => setState(() => _showConfirm = !_showConfirm),
                        tooltip: _showConfirm ? 'Sembunyikan sandi' : 'Lihat sandi',
                        icon: Icon(
                          _showConfirm ? Icons.visibility_off : Icons.visibility,
                          color: const Color(0xFF475569),
                          size: 20,
                        ),
                      ),
                    ),
                    if (widget.errorMessage != null && widget.errorMessage!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      AuthErrorNotice(message: widget.errorMessage!),
                    ],
                    const SizedBox(height: 14),
                    AuthActionButton(
                      label: widget.isLoading ? 'Menyimpan...' : 'Done',
                      enabled: matches && !widget.isLoading,
                      onPressed: widget.onDone,
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
