import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Splits a user's stored Minat / interest string into clean chip values without dropping copy.
List<String> parseBeveledInterestTokens(String? raw) {
  final trimmed = (raw ?? '').trim();
  if (trimmed.isEmpty || trimmed == '-' || trimmed.toLowerCase() == 'belum diisi.' || trimmed.toLowerCase() == 'belum diatur') {
    return const <String>[];
  }
  final parts = trimmed
      .split(RegExp(r'[,;\n]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
  final seen = <String>{};
  final unique = <String>[];
  for (final item in parts) {
    final key = item.toLowerCase();
    if (seen.add(key)) unique.add(item);
  }
  return unique;
}

/// Beveled white chip with royal-blue bold typography matching Edit Profile's signature Minat pill.
class BeveledInterestChip extends StatelessWidget {
  final String label;
  final double fontSize;

  const BeveledInterestChip({
    super.key,
    required this.label,
    this.fontSize = 11.5,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(color: Color(0xFFCBD5E1), offset: Offset(0, 2.5), blurRadius: 0),
          BoxShadow(color: Color(0x1A0E295E), offset: Offset(0, 6), blurRadius: 12),
        ],
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'Plus Jakarta Sans',
          fontFamilyFallback: const ['Plus Jakarta Sans', 'Arial', 'sans-serif'],
          color: AppTokens.royalBlueAccent,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.15,
        ),
      ),
    );
  }
}

/// Renders one or more Minat values as beveled white chips with royal-blue font.
class BeveledInterestChips extends StatelessWidget {
  final List<String> items;
  final String emptyLabel;
  final Key? groupKey;
  final double fontSize;

  const BeveledInterestChips({
    super.key,
    required this.items,
    this.emptyLabel = 'Belum diisi.',
    this.groupKey,
    this.fontSize = 11.5,
  });

  factory BeveledInterestChips.fromText({
    Key? key,
    Key? groupKey,
    required String? text,
    String emptyLabel = 'Belum diisi.',
    double fontSize = 11.5,
  }) => BeveledInterestChips(
    key: key,
    groupKey: groupKey,
    items: parseBeveledInterestTokens(text),
    emptyLabel: emptyLabel,
    fontSize: fontSize,
  );

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Text(
        emptyLabel,
        key: groupKey,
        style: const TextStyle(
          fontFamily: 'Arial',
          color: Color(0xFF64748B),
          fontSize: 13,
          fontWeight: FontWeight.w400,
          height: 1.35,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 3),
      child: Wrap(
        key: groupKey,
        spacing: 8,
        runSpacing: 7,
        children: [
          for (final tag in items) BeveledInterestChip(label: tag, fontSize: fontSize),
        ],
      ),
    );
  }
}
