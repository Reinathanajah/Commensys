import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import 'auth_otp_cell_tile.dart';

class AuthOtpCellsBox extends StatelessWidget {
  final String otpCode;
  final bool isOtpVerified;
  final Animation<double> cursorBlinkAnimation;
  final VoidCallback onResendOtp;
  final Widget? inputOverlay;
  final String? localDevHint;
  final VoidCallback? onApplyLocalDevHint;

  const AuthOtpCellsBox({
    super.key,
    required this.otpCode,
    required this.isOtpVerified,
    required this.cursorBlinkAnimation,
    required this.onResendOtp,
    this.inputOverlay,
    this.localDevHint,
    this.onApplyLocalDevHint,
  });

  @override
  Widget build(BuildContext context) {
    final otpRow = LayoutBuilder(
      builder: (context, constraints) {
        final cellWidth = ((constraints.maxWidth - 30) / 6).clamp(30.0, 44.0);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(6, (idx) {
            return AuthOtpDigitCell(
              char: idx < otpCode.length ? otpCode[idx] : '',
              isCurrent: idx == otpCode.length && !isOtpVerified,
              cellWidth: cellWidth,
              cursorBlinkAnimation: cursorBlinkAnimation,
            );
          }),
        );
      },
    );
    final hint = (localDevHint ?? '').trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          Stack(
            children: [
              otpRow,
              if (inputOverlay != null) Positioned.fill(child: inputOverlay!),
            ],
          ),
          const SizedBox(height: 8),
          AuthOtpCellsStatusRow(
            isOtpVerified: isOtpVerified,
            onResendOtp: onResendOtp,
          ),
          if (hint.isNotEmpty && !isOtpVerified)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextButton(
                key: const Key('otp_local_dev_hint_btn'),
                onPressed: onApplyLocalDevHint,
                style: TextButton.styleFrom(
                  backgroundColor: const Color(0xFFEFF6FF),
                  foregroundColor: AppTokens.navyCanvasTop,
                  side: const BorderSide(color: Color(0xFFBFDBFE)),
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                child: Text(
                  'Mode lokal, kode OTP: $hint',
                  style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
