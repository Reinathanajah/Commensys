import 'package:flutter/material.dart';

import '../../../widgets/auth/auth_form_widgets.dart';
import '../../../widgets/auth/widgets/auth_card_shell.dart';

/// Form 1 of the in-app Change Password flow prompting old password before converging on Change Password Form 2.
class AuthVerifyCurrentPasswordView extends StatefulWidget {
  final TextEditingController currentPasswordController;
  final String? errorMessage;
  final bool isLoading;
  final VoidCallback onVerify;
  final VoidCallback onForgotPassword;
  final VoidCallback onBack;

  const AuthVerifyCurrentPasswordView({
    super.key,
    required this.currentPasswordController,
    this.errorMessage,
    this.isLoading = false,
    required this.onVerify,
    required this.onForgotPassword,
    required this.onBack,
  });

  @override
  State<AuthVerifyCurrentPasswordView> createState() => _AuthVerifyCurrentPasswordViewState();
}

class _AuthVerifyCurrentPasswordViewState extends State<AuthVerifyCurrentPasswordView> {
  bool _showPassword = false;

  @override
  Widget build(BuildContext context) {
    return AuthFormCard(
      title: 'Change Password',
      subtitle: 'Masukkan kata sandi lama Anda untuk melanjutkan.',
      onBack: widget.onBack,
      child: AutofillGroup(
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: widget.currentPasswordController,
          builder: (_, val, __) {
            final ready = val.text.isNotEmpty && !widget.isLoading;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AuthUnderlineInput(
                  key: const Key('verify_current_pwd_input'),
                  controller: widget.currentPasswordController,
                  hintText: 'Current Password',
                  obscureText: !_showPassword,
                  isPassword: true,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  isValid: val.text.isNotEmpty,
                  onSubmitted: ready ? (_) => widget.onVerify() : null,
                  suffix: IconButton(
                    onPressed: () => setState(() => _showPassword = !_showPassword),
                    tooltip: _showPassword ? 'Sembunyikan sandi' : 'Lihat sandi',
                    icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility, color: const Color(0xFF475569), size: 20),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('verify_current_forgot_pwd_btn'),
                    onPressed: widget.isLoading ? null : widget.onForgotPassword,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    child: const Text('Forgot Password?', style: TextStyle(fontFamily: 'Arial', fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ),
                ),
                if (widget.errorMessage != null && widget.errorMessage!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  AuthErrorNotice(message: widget.errorMessage!),
                ],
                const SizedBox(height: 10),
                AuthActionButton(
                  key: const Key('verify_current_pwd_submit'),
                  label: widget.isLoading ? 'Memverifikasi...' : 'Lanjut',
                  enabled: ready,
                  onPressed: widget.onVerify,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
