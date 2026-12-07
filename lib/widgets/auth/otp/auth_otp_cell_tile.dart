import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';

/// 4.jpeg tactile neo-brutalist offset-lip OTP digit cell scaling cleanly down to 320px viewports.
class AuthOtpDigitCell extends StatelessWidget {
  final String char;
  final bool isCurrent;
  final double cellWidth;
  final Animation<double> cursorBlinkAnimation;

  const AuthOtpDigitCell({
    super.key,
    required this.char,
    required this.isCurrent,
    this.cellWidth = 40,
    required this.cursorBlinkAnimation,
  });

  @override
  Widget build(BuildContext context) {
    final activeOrFilled = isCurrent || char.isNotEmpty;
    return AnimatedContainer(
      duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? Duration.zero : const Duration(milliseconds: 160),
      width: cellWidth,
      height: 46,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: activeOrFilled ? const Color(0xFF93C5FD) : const Color(0x80FFFFFF),
          width: isCurrent ? 2.0 : 1.3,
        ),
        boxShadow: activeOrFilled
            ? const [BoxShadow(color: Color(0xFF93C5FD), offset: Offset(0, 2.5), blurRadius: 0)]
            : const [],
      ),
      child: Center(
        child: char.isNotEmpty
            ? Text(
                char,
                style: const TextStyle(
                  color: AppTokens.navyCanvasTop,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'monospace',
                ),
              )
            : (isCurrent
                  ? FadeTransition(
                      opacity: cursorBlinkAnimation,
                      child: Container(
                        width: 2,
                        height: 20,
                        decoration: BoxDecoration(
                          color: AppTokens.royalBlueAccent,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    )
                  : const SizedBox.shrink()),
      ),
    );
  }
}

class AuthOtpCellsStatusRow extends StatelessWidget {
  final bool isOtpVerified;
  final VoidCallback onResendOtp;

  const AuthOtpCellsStatusRow({
    super.key,
    required this.isOtpVerified,
    required this.onResendOtp,
  });

  @override
  Widget build(BuildContext context) {
    if (isOtpVerified) {
      return const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.check_circle, color: Color(0xFF86EFAC), size: 16),
          SizedBox(width: 6),
          Flexible(
            child: Text(
              'Kode Terverifikasi! Mengalihkan...',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Color(0xFF86EFAC), fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Flexible(
          child: Text(
            'Tidak menerima kode?',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 11.5),
          ),
        ),
        TextButton(
          onPressed: onResendOtp,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            minimumSize: const Size(44, 44),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          child: const Text(
            'Kirim Ulang',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              decoration: TextDecoration.underline,
              decorationColor: Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}
