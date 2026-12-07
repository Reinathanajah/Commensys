import 'package:flutter/material.dart';

import '../../../screens/auth/password/password_strength.dart';
import '../auth_form_widgets.dart';
import 'password_requirements_grid.dart';

/// Password entry configured with AutofillHints.newPassword so Chrome/OS password
/// managers auto-trigger strong-password suggestions, paired with live criteria pills.
class PasswordRecommendationField extends StatefulWidget {
  final TextEditingController passwordController;
  final TextEditingController confirmPasswordController;
  final String hintText;
  final VoidCallback? onChanged;
  final Widget? inlineConfirmField;

  const PasswordRecommendationField({
    super.key,
    required this.passwordController,
    required this.confirmPasswordController,
    this.hintText = 'Password',
    this.onChanged,
    this.inlineConfirmField,
  });

  @override
  State<PasswordRecommendationField> createState() => _PasswordRecommendationFieldState();
}

class _PasswordRecommendationFieldState extends State<PasswordRecommendationField> {
  bool _showPassword = false;

  @override
  Widget build(BuildContext context) {
    final hasInline = widget.inlineConfirmField != null;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.passwordController,
      builder: (_, val, __) {
        final isValid = PasswordChecklistState.evaluate(val.text).isComplete;
        final pwdInput = AuthUnderlineInput(
          controller: widget.passwordController,
          hintText: widget.hintText,
          obscureText: !_showPassword,
          isPassword: true,
          compact: hasInline,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.newPassword],
          isValid: isValid,
          onChanged: widget.onChanged == null ? null : (_) => widget.onChanged!(),
          suffix: IconButton(
            onPressed: () => setState(() => _showPassword = !_showPassword),
            tooltip: _showPassword ? 'Sembunyikan sandi' : 'Lihat sandi',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 34, height: 38),
            icon: Icon(
              _showPassword ? Icons.visibility_off : Icons.visibility,
              color: const Color(0xFF475569),
              size: hasInline ? 18 : 20,
            ),
          ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasInline)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: pwdInput),
                  const SizedBox(width: 8),
                  Expanded(child: widget.inlineConfirmField!),
                ],
              )
            else
              pwdInput,
            const SizedBox(height: 8),
            PasswordRequirementsGrid(password: val.text),
          ],
        );
      },
    );
  }
}
