import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/profile_validation.dart';
import 'auth_form_widgets.dart';
import 'sign_in/auth_sign_in_chrome.dart';
import 'sign_up/auth_sign_up_fields.dart';
import 'widgets/auth_card_shell.dart';

/// Registration view supporting native browser/OS password autofill and 60% 4.jpeg + 40% 3.jpeg framing.
class AuthSignUpView extends StatefulWidget {
  final TextEditingController nameController;
  final TextEditingController phoneController;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final TextEditingController confirmPasswordController;
  final String? errorMessage;
  final bool isLoading;
  final ApiClient? apiClient;
  final VoidCallback onSignUp;
  final VoidCallback onSwitchToSignIn;
  final VoidCallback? onBackToWelcome;

  const AuthSignUpView({
    super.key,
    required this.nameController,
    required this.phoneController,
    required this.emailController,
    required this.passwordController,
    required this.confirmPasswordController,
    this.errorMessage,
    this.isLoading = false,
    this.apiClient,
    required this.onSignUp,
    required this.onSwitchToSignIn,
    this.onBackToWelcome,
  });

  @override
  State<AuthSignUpView> createState() => _AuthSignUpViewState();
}

class _AuthSignUpViewState extends State<AuthSignUpView> {
  bool _showConfirmPassword = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensurePhonePrefix());
  }

  @override
  void didUpdateWidget(covariant AuthSignUpView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phoneController != widget.phoneController || widget.phoneController.text.trim().isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensurePhonePrefix());
    }
  }

  void _ensurePhonePrefix() {
    if (!mounted) return;
    final next = prefillIndonesiaPhone(widget.phoneController.text);
    if (next != widget.phoneController.text) {
      widget.phoneController.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthFormCard(
      title: 'Sign Up',
      subtitle: '',
      onBack: widget.onBackToWelcome,
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthSignUpFields(
              nameController: widget.nameController,
              phoneController: widget.phoneController,
              emailController: widget.emailController,
              passwordController: widget.passwordController,
              confirmPasswordController: widget.confirmPasswordController,
              showConfirmPassword: _showConfirmPassword,
              apiClient: widget.apiClient,
              onPhoneTap: _ensurePhonePrefix,
              onToggleConfirmPassword: () => setState(() => _showConfirmPassword = !_showConfirmPassword),
              onSubmitted: widget.isLoading ? null : widget.onSignUp,
            ),
            if (widget.errorMessage != null) ...[
              const SizedBox(height: 8),
              AuthErrorNotice(message: widget.errorMessage!),
            ],
            const SizedBox(height: 14),
            AuthActionButton(
              label: widget.isLoading ? 'Signing up...' : 'Sign Up',
              enabled: !widget.isLoading,
              onPressed: widget.onSignUp,
            ),
            const SizedBox(height: 6),
            AuthSwitchModeFooter(
              prompt: 'Sudah punya akun? ',
              actionLabel: 'Sign in',
              onTap: widget.onSwitchToSignIn,
            ),
          ],
        ),
      ),
    );
  }
}
