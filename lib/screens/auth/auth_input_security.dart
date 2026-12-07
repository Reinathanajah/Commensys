import 'package:flutter/services.dart';

import 'auth_screen_controller.dart';

/// Client-side input sanitization and injection defense aligned with backend payload_inspector.
class AuthInputSecurity {
  static final RegExp _controlAndBidiChars = RegExp(
    r'[\x00-\x1F\x7F\u200B-\u200F\u202A-\u202E]',
  );

  static final RegExp _scriptInjectionPattern = RegExp(
    r'(<script[\s/>]|</script>|javascript\s*:|vbscript\s*:|data\s*:\s*text/html|'
    r'<iframe[\s/>]|<object[\s/>]|<embed[\s/>]|\bon[a-z]{3,20}\s*=)',
    caseSensitive: false,
  );

  static final RegExp _sqlInjectionPattern = RegExp(
    r"(\bunion\s+(?:all\s+)?select\b|\bdrop\s+table\b|\balter\s+table\b|"
    r"\bexec(?:\s|\+)+(?:s|x)p_|\bwaitfor\s+delay\b|;\s*(?:drop|delete|insert|update|alter)\b|"
    r"(?:'|%27)\s*(?:or|and)\s*['\x22]?[a-z0-9_]+['\x22]?\s*=\s*['\x22]?[a-z0-9_]+)",
    caseSensitive: false,
  );

  static final RegExp _protoPollutionPattern = RegExp(
    r'(?:^|\.)(?:__proto__|constructor|prototype)(?:$|\.)',
    caseSensitive: false,
  );

  static List<TextInputFormatter> formatters({
    bool isPhone = false,
    bool isEmail = false,
    bool isPassword = false,
  }) {
    final maxLen = isPhone ? 24 : (isEmail ? 254 : (isPassword ? 128 : 80));
    return [
      FilteringTextInputFormatter.deny(_controlAndBidiChars),
      if (isPhone) FilteringTextInputFormatter.allow(RegExp(r'[0-9+\-\s().]')),
      LengthLimitingTextInputFormatter(maxLen),
    ];
  }

  static bool hasUnsafePayload(String raw, {bool isPassword = false}) {
    final value = raw.trim();
    if (value.isEmpty) return false;
    if (_controlAndBidiChars.hasMatch(value)) return true;
    if (!isPassword) {
      if (_scriptInjectionPattern.hasMatch(value)) return true;
      if (_sqlInjectionPattern.hasMatch(value)) return true;
      if (_protoPollutionPattern.hasMatch(value)) return true;
    }
    return false;
  }

  static String? detectAuthFormThreat({
    String? username,
    String? name,
    String? phone,
    String? email,
    String? password,
    String? confirmPassword,
  }) {
    for (final raw in [username, name, phone, email]) {
      if (raw != null && hasUnsafePayload(raw)) {
        return 'Input ditolak: terdeteksi karakter atau pola berbahaya.';
      }
    }
    for (final pwd in [password, confirmPassword]) {
      if (pwd != null && hasUnsafePayload(pwd, isPassword: true)) {
        return 'Kata sandi mengandung karakter kontrol tidak valid.';
      }
    }
    return null;
  }

  /// Validates fields for injection threats before delegating unchanged controller submit.
  static void submitGuarded(
    AuthScreenController ctrl, {
    required bool isSignUp,
  }) {
    final c = ctrl.controllers;
    final threat = isSignUp
        ? detectAuthFormThreat(
            name: c.name.text,
            phone: c.signUpPhone.text,
            email: c.email.text,
            password: c.password.text,
            confirmPassword: c.confirmPassword.text,
          )
        : detectAuthFormThreat(
            username: c.username.text,
            phone: c.phone.text,
            password: c.password.text,
          );
    if (threat != null) {
      ctrl.mutate(() => ctrl.errorMessage = threat);
      return;
    }
    isSignUp ? ctrl.handleSignUp() : ctrl.handleSignIn();
  }
}
