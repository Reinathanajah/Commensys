import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Shared Commensys ice-tinted input decoration (`4.jpeg` satin surface + royal-blue focus).
InputDecoration civicProfileInputDecoration(String hint, {String? prefixText, Widget? suffixIcon}) {
  return InputDecoration(
    hintText: hint,
    prefixText: prefixText,
    suffixIcon: suffixIcon,
    prefixStyle: const TextStyle(
      fontFamily: 'Arial',
      color: AppTokens.navyCanvasMid,
      fontWeight: FontWeight.w700,
      fontSize: 12.5,
    ),
    hintStyle: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12),
    counterStyle: const TextStyle(fontFamily: 'Arial', color: Color(0xFF52525B), fontSize: 12, fontWeight: FontWeight.w600),
    filled: true,
    fillColor: AppTokens.surfaceIceTint,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: AppTokens.controlBorder),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: AppTokens.controlBorder),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: AppTokens.royalBlueAccent, width: 1.6),
    ),
  );
}
