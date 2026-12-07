import 'package:flutter/material.dart';

import '../../services/auth_session_service.dart';
import 'auth_form_widgets.dart';
import 'sign_in/auth_sign_in_chrome.dart';
import 'widgets/auth_card_shell.dart';

/// Sign-in form styled with 60% 4.jpeg ice texture + 40% 3.jpeg structure.
class AuthSignInView extends StatefulWidget {
  final TextEditingController usernameController;
  final TextEditingController phoneController;
  final TextEditingController passwordController;
  final String? errorMessage;
  final String? statusMessage;
  final bool isLoading;
  final VoidCallback onSignIn;
  final VoidCallback onSwitchToSignUp;
  final VoidCallback? onForgotPassword;
  final VoidCallback? onBackToWelcome;
  final ValueChanged<TestAccountPreset>? onSelectPreset;
  final List<TestAccountPreset>? presets;
  final bool loginWithEmailOtp;
  final ValueChanged<bool>? onToggleEmailOtp;

  const AuthSignInView({
    super.key,
    required this.usernameController,
    required this.phoneController,
    required this.passwordController,
    this.errorMessage,
    this.statusMessage,
    this.isLoading = false,
    required this.onSignIn,
    required this.onSwitchToSignUp,
    this.onForgotPassword,
    this.onBackToWelcome,
    this.onSelectPreset,
    this.presets,
    this.loginWithEmailOtp = false,
    this.onToggleEmailOtp,
  });

  @override
  State<AuthSignInView> createState() => _AuthSignInViewState();
}

class _AuthSignInViewState extends State<AuthSignInView> {
  bool _showPassword = false;

  @override
  Widget build(BuildContext context) {
    final hasStatus = widget.statusMessage != null && widget.statusMessage!.isNotEmpty;
    return AuthFormCard(
      title: 'Sign in',
      subtitle: hasStatus ? widget.statusMessage! : 'Masuk ke akun Commensys Anda.',
      subtitleColor: hasStatus ? const Color(0xFF86EFAC) : null,
      onBack: widget.onBackToWelcome,
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.usernameController,
              builder: (_, val, __) => AuthUnderlineInput(
                controller: widget.usernameController, hintText: 'Username', isIdentifier: true,
                textInputAction: TextInputAction.next, autofillHints: const [AutofillHints.username], isValid: val.text.trim().length >= 3,
              ),
            ),
            const SizedBox(height: 11),
            AuthUnderlineInput(
              controller: widget.passwordController, hintText: 'Password', obscureText: !_showPassword,
              isPassword: true, textInputAction: TextInputAction.done, autofillHints: const [AutofillHints.password],
              onSubmitted: widget.isLoading ? null : (_) => widget.onSignIn(),
              suffix: IconButton(
                onPressed: () => setState(() => _showPassword = !_showPassword),
                tooltip: _showPassword ? 'Sembunyikan sandi' : 'Lihat sandi',
                icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility, color: const Color(0xFF475569), size: 20),
              ),
            ),
            const SizedBox(height: 4),
            if (widget.onForgotPassword != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: widget.isLoading ? null : widget.onForgotPassword,
                  style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 6)),
                  child: const Text('Forgot Password?', style: TextStyle(fontFamily: 'Arial', fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ),
            if (widget.errorMessage != null) ...[const SizedBox(height: 8), AuthErrorNotice(message: widget.errorMessage!)],
            const SizedBox(height: 10),
            AuthActionButton(label: widget.isLoading ? 'Signing in...' : 'Sign in', enabled: !widget.isLoading, onPressed: widget.onSignIn),
            const SizedBox(height: 6),
            AuthSignInFooter(onSwitchToSignUp: widget.onSwitchToSignUp),
          ],
        ),
      ),
    );
  }
}
