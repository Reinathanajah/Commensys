import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../screens/auth/auth_input_security.dart';
import '../../theme/app_tokens.dart';

export 'widgets/auth_action_buttons.dart';

/// Textured light-card input with 4.jpeg tactile bottom lip on focused/valid states,
/// post-interaction tracking (`validate-input-after-interaction`), and XSS/SQLi input guards.
class AuthUnderlineInput extends StatefulWidget {
  final TextEditingController controller;
  final String hintText;
  final bool obscureText, isPassword, isPhone, isEmail, isIdentifier, isValid, compact;
  final FocusNode? focusNode;
  final VoidCallback? onTap;
  final ValueChanged<String>? onChanged, onSubmitted;
  final Widget? suffix;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;

  const AuthUnderlineInput({
    super.key,
    required this.controller,
    required this.hintText,
    this.obscureText = false,
    this.isPassword = false,
    this.isPhone = false,
    this.isEmail = false,
    this.isIdentifier = false,
    this.isValid = false,
    this.compact = false,
    this.focusNode,
    this.onTap,
    this.onChanged,
    this.onSubmitted,
    this.suffix,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.inputFormatters,
  });

  @override
  State<AuthUnderlineInput> createState() => _AuthUnderlineInputState();
}

class _AuthUnderlineInputState extends State<AuthUnderlineInput> {
  FocusNode? _internalFocus;
  bool _focused = false;

  FocusNode get _effectiveFocus => widget.focusNode ?? (_internalFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _effectiveFocus.addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(covariant AuthUnderlineInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_handleFocusChange);
      _effectiveFocus.addListener(_handleFocusChange);
    }
  }

  void _handleFocusChange() {
    if (mounted && _focused != _effectiveFocus.hasFocus) {
      setState(() => _focused = _effectiveFocus.hasFocus);
    }
  }

  @override
  void dispose() {
    _effectiveFocus.removeListener(_handleFocusChange);
    _internalFocus?.dispose();
    super.dispose();
  }

  Widget? _resolveSuffixIcon() {
    if (widget.suffix != null) return widget.suffix;
    if (!widget.isValid) return null;
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Semantics(
        label: 'Input valid',
        child: const Icon(Icons.check_rounded, size: 20, color: AppTokens.royalBlueAccent),
      ),
    );
  }

  InputDecoration _buildDecoration(Widget? resolvedSuffix) => InputDecoration(
    hintText: widget.hintText,
    hintStyle: TextStyle(fontFamily: 'Arial', color: const Color(0xFF475569), fontSize: widget.compact ? 12.5 : 14, fontWeight: FontWeight.w400),
    filled: true,
    fillColor: Colors.white,
    hoverColor: Colors.white,
    isDense: true,
    contentPadding: widget.compact ? const EdgeInsets.fromLTRB(11, 13, 0, 13) : const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    suffixIcon: resolvedSuffix,
    suffixIconConstraints: widget.compact ? const BoxConstraints(minWidth: 34, minHeight: 40) : const BoxConstraints(minWidth: 40, minHeight: 40),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: widget.isValid ? const Color(0xFF93C5FD) : AppTokens.controlBorder, width: widget.isValid ? 1.6 : 1.1),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF93C5FD), width: 1.9),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isSecret = widget.isPassword || widget.obscureText;
    final effectiveFormatters = widget.inputFormatters ??
        AuthInputSecurity.formatters(isPhone: widget.isPhone, isEmail: widget.isEmail, isPassword: isSecret);
    final disableTextAssist = isSecret || widget.isEmail || widget.isPhone || widget.isIdentifier;
    final showLip = _focused || widget.isValid;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: showLip ? const [BoxShadow(color: Color(0xFF93C5FD), offset: Offset(0, 2.5), blurRadius: 0)] : const [],
      ),
      child: TextField(
        controller: widget.controller,
        focusNode: _effectiveFocus,
        onTap: widget.onTap,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        autofillHints: widget.autofillHints,
        inputFormatters: effectiveFormatters,
        autocorrect: !disableTextAssist,
        enableSuggestions: !(isSecret || widget.isIdentifier),
        style: TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, color: AppTokens.navyCanvasTop, fontSize: widget.compact ? 13 : 14, fontWeight: FontWeight.w600),
        cursorColor: AppTokens.royalBlueAccent,
        decoration: _buildDecoration(_resolveSuffixIcon()),
      ),
    );
  }
}
