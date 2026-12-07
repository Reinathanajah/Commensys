class PasswordChecklistState {
  static final RegExp _upperRe = RegExp(r'[A-Z]');
  static final RegExp _digitRe = RegExp(r'\d');
  static final RegExp _symbolRe = RegExp(r'[!@#$%^&*(),.?":{}|<>_\-\[\]\\/+=~`;\x27]');

  final bool minLength;
  final bool hasUppercase;
  final bool hasDigit;
  final bool hasSymbol;

  const PasswordChecklistState({
    required this.minLength,
    required this.hasUppercase,
    required this.hasDigit,
    required this.hasSymbol,
  });

  bool get isComplete => minLength && hasUppercase && hasDigit && hasSymbol;

  factory PasswordChecklistState.evaluate(String raw) {
    return PasswordChecklistState(
      minLength: raw.length >= 8,
      hasUppercase: _upperRe.hasMatch(raw),
      hasDigit: _digitRe.hasMatch(raw),
      hasSymbol: _symbolRe.hasMatch(raw),
    );
  }
}
