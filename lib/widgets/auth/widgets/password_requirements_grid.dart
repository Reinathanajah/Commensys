import 'package:flutter/material.dart';

import '../../../screens/auth/password/password_strength.dart';

/// Borderless password rule indicator where only the circular dot fills light green when satisfied.
class PasswordRequirementsGrid extends StatelessWidget {
  final String password;

  const PasswordRequirementsGrid({super.key, required this.password});

  @override
  Widget build(BuildContext context) {
    final state = PasswordChecklistState.evaluate(password);
    final items = <(String, bool)>[
      ('Min 8 Karakter', state.minLength),
      ('1 Huruf Besar', state.hasUppercase),
      ('1 Angka', state.hasDigit),
      ('1 Simbol', state.hasSymbol),
    ];

    return Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        for (final (label, met) in items)
          Builder(
            builder: (_) {
              final slug = label.toLowerCase().replaceAll(' ', '_');
              return Row(
                key: Key('pwd_req_$slug'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: Key('pwd_dot_$slug'),
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: met ? const Color(0xFF4ADE80) : Colors.transparent,
                      border: met ? null : Border.all(color: const Color(0x99FFFFFF), width: 1.4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: 'Arial',
                      fontSize: 12,
                      fontWeight: met ? FontWeight.w700 : FontWeight.w500,
                      color: met ? Colors.white : const Color(0xFFCBD5E1),
                    ),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}
