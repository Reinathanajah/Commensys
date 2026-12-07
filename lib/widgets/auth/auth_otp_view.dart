import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth_form_widgets.dart';
import 'otp/auth_otp_cells_box.dart';
import 'widgets/auth_card_shell.dart';

/// Check email and 6-digit OTP verification using native OS mobile/desktop keyboard input.
class AuthOtpView extends StatefulWidget {
  final String email, otpCode;
  final bool isOtpVerified, isEmailAuthEnabled, isResetFlow;
  final String? errorMessage, devOtpHint, devResetToken;
  final Animation<double> cursorBlinkAnimation;
  final ValueChanged<String> onOtpDigit;
  final VoidCallback onOtpBackspace, onResendOtp;
  final VoidCallback? onBackToSignIn, onOpenDevMagicResetLink;

  const AuthOtpView({
    super.key,
    required this.email, required this.otpCode, required this.isOtpVerified,
    this.errorMessage, this.isEmailAuthEnabled = true, this.devOtpHint, this.devResetToken, this.isResetFlow = false,
    required this.cursorBlinkAnimation, required this.onOtpDigit,
    required this.onOtpBackspace, required this.onResendOtp, this.onBackToSignIn, this.onOpenDevMagicResetLink,
  });

  @override
  State<AuthOtpView> createState() => _AuthOtpViewState();
}

class _AuthOtpViewState extends State<AuthOtpView> {
  static const _digits = [
    LogicalKeyboardKey.digit0, LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
  ];
  static const _numpads = [
    LogicalKeyboardKey.numpad0, LogicalKeyboardKey.numpad1, LogicalKeyboardKey.numpad2, LogicalKeyboardKey.numpad3, LogicalKeyboardKey.numpad4,
    LogicalKeyboardKey.numpad5, LogicalKeyboardKey.numpad6, LogicalKeyboardKey.numpad7, LogicalKeyboardKey.numpad8, LogicalKeyboardKey.numpad9,
  ];

  late final FocusNode _focus = FocusNode(onKeyEvent: _handleKey);
  late final TextEditingController _ctrl = TextEditingController(text: widget.otpCode);

  @override
  void didUpdateWidget(covariant AuthOtpView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.otpCode != _ctrl.text) {
      _ctrl.value = TextEditingValue(text: widget.otpCode, selection: TextSelection.collapsed(offset: widget.otpCode.length));
    }
  }

  @override
  void dispose() { _focus.dispose(); _ctrl.dispose(); super.dispose(); }

  String? _digitForKey(LogicalKeyboardKey key) {
    final i = _digits.indexOf(key);
    if (i >= 0) return '$i';
    final n = _numpads.indexOf(key);
    return n >= 0 ? '$n' : null;
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    // On Web, the native <input> dispatches DOM input -> onChanged; intercepting keys double-types digits.
    if (kIsWeb || event is! KeyDownEvent || widget.isOtpVerified) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.backspace || event.logicalKey == LogicalKeyboardKey.delete) {
      widget.onOtpBackspace();
      return KeyEventResult.handled;
    }
    final ch = event.character;
    final digit = _digitForKey(event.logicalKey) ?? ((ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) ? ch : null);
    if (digit == null) return KeyEventResult.ignored;
    widget.onOtpDigit(digit);
    return KeyEventResult.handled;
  }

  void _syncTypedCode(String raw) {
    if (widget.isOtpVerified) return;
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    final next = digits.length > 6 ? digits.substring(0, 6) : digits;
    final current = widget.otpCode;
    if (next == current) return;
    final common = next.startsWith(current) ? current.length : (current.startsWith(next) ? next.length : 0);
    for (var i = 0; i < current.length - common; i++) { widget.onOtpBackspace(); }
    for (var i = common; i < next.length; i++) { widget.onOtpDigit(next[i]); }
  }

  @override
  Widget build(BuildContext context) {
    final targetLabel = widget.email.trim().isNotEmpty ? widget.email.trim() : 'email Anda';
    if (widget.isResetFlow) {
      final hasLocalMagic = !widget.isEmailAuthEnabled && (widget.devResetToken?.trim().isNotEmpty == true);
      return AuthFormCard(
        title: 'Check your Email',
        subtitle: 'Buka tautan pemulihan di email Anda (berlaku 1 menit).',
        onBack: widget.onBackToSignIn,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text.rich(
              TextSpan(
                style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFE2E8F0), fontSize: 13, height: 1.4),
                children: [
                  const TextSpan(text: 'Tautan pemulihan kata sandi dikirim ke '),
                  TextSpan(
                    text: targetLabel,
                    style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  const TextSpan(text: '. Klik tautan tersebut untuk memilih kata sandi baru.'),
                ],
              ),
              textAlign: TextAlign.center,
            ),
            if (hasLocalMagic && widget.onOpenDevMagicResetLink != null) ...[
              const SizedBox(height: 14),
              AuthActionButton(
                key: const Key('reset_magic_link_local_btn'),
                label: 'Buka Tautan Reset',
                enabled: true,
                onPressed: widget.onOpenDevMagicResetLink!,
              ),
            ],
            const SizedBox(height: 10),
            TextButton(
              key: const Key('reset_magic_link_resend_btn'),
              onPressed: widget.onResendOtp,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size(44, 44),
              ),
              child: const Text('Kirim ulang tautan', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            ),
            if (widget.errorMessage != null && widget.errorMessage!.isNotEmpty) ...[
              const SizedBox(height: 8),
              AuthErrorNotice(message: widget.errorMessage!),
            ],
          ],
        ),
      );
    }
    final nativeOtpField = Opacity(
      opacity: 0.0,
      child: TextField(
        key: const Key('otp_native_input'),
        controller: _ctrl, focusNode: _focus, autofocus: true, readOnly: widget.isOtpVerified,
        keyboardType: TextInputType.number, textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        showCursor: false, enableInteractiveSelection: false, cursorWidth: 0,
        style: const TextStyle(color: Colors.transparent, fontSize: 1),
        decoration: const InputDecoration(border: InputBorder.none, isCollapsed: true, counterText: ''),
        onChanged: _syncTypedCode,
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _focus.requestFocus(),
      child: AuthFormCard(
        title: 'Check your Email',
        subtitle: widget.isResetFlow
            ? 'Buka tautan di email atau masukkan 6 digit kode (berlaku 1 menit).'
            : 'Masukkan 6 digit kode verifikasi (berlaku 1 menit).',
        onBack: widget.onBackToSignIn,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text.rich(
              TextSpan(
                style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFE2E8F0), fontSize: 12.5, height: 1.35),
                children: [
                  const TextSpan(text: 'Kode dikirim ke '),
                  TextSpan(text: targetLabel, style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontWeight: FontWeight.w700)),
                ],
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            AuthOtpCellsBox(
              otpCode: widget.otpCode, isOtpVerified: widget.isOtpVerified,
              cursorBlinkAnimation: widget.cursorBlinkAnimation, onResendOtp: widget.onResendOtp, inputOverlay: nativeOtpField,
              localDevHint: (!widget.isEmailAuthEnabled && !widget.isOtpVerified) ? widget.devOtpHint : null,
              onApplyLocalDevHint: () => widget.onOtpDigit('auto'),
            ),
            if (widget.errorMessage != null && widget.errorMessage!.isNotEmpty) ...[const SizedBox(height: 8), AuthErrorNotice(message: widget.errorMessage!)],
          ],
        ),
      ),
    );
  }
}
