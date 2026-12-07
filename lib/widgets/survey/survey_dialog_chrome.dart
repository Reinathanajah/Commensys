import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

class SurveyDialogFooter extends StatelessWidget {
  final int step;
  final bool isSubmitting;
  final VoidCallback onBack;
  final VoidCallback onPrimary;

  const SurveyDialogFooter({
    super.key,
    required this.step,
    required this.isSubmitting,
    required this.onBack,
    required this.onPrimary,
  });

  @override
  Widget build(BuildContext context) {
    final primaryBtn = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: isSubmitting
            ? const []
            : const [
                BoxShadow(color: Color(0xFF93C5FD), offset: Offset(0, 3), blurRadius: 0),
                BoxShadow(color: Color(0x330A1938), offset: Offset(0, 8), blurRadius: 16),
              ],
      ),
      child: FilledButton(
        key: const Key('survey-primary-btn'),
        onPressed: isSubmitting ? null : onPrimary,
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: AppTokens.navyCanvasTop,
          disabledBackgroundColor: const Color(0xFFCBD5E1),
          disabledForegroundColor: const Color(0xFF475569),
          minimumSize: const Size(128, 46),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: Text(
          isSubmitting ? 'Menyimpan...' : (step == 0 ? 'Lanjut' : 'Simpan Profil'),
          style: const TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700),
        ),
      ),
    );
    if (step == 0) {
      return Align(alignment: Alignment.centerRight, child: primaryBtn);
    }
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        TextButton(
          key: const Key('survey-back-btn'),
          onPressed: isSubmitting ? null : onBack,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: Colors.transparent,
            minimumSize: const Size(76, 46),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Kembali', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w600)),
        ),
        primaryBtn,
      ],
    );
  }
}
