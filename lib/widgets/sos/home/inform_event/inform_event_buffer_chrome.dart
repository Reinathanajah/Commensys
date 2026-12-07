import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import '../../../survey/survey_bottom_progress_bar.dart';

/// Claude-inspired buffer dialog header reusing SurveyTimelineHeader for horizontal symmetry.
class InformEventDialogHeader extends StatelessWidget {
  final int step;
  final bool isSubmitting;
  final VoidCallback onClose;

  const InformEventDialogHeader({
    super.key,
    required this.step,
    required this.isSubmitting,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        SurveyTimelineHeader(step: step),
        IconButton(
          key: const Key('inform_event_close_btn'),
          onPressed: isSubmitting ? null : onClose,
          tooltip: 'Tutup',
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          icon: const Icon(Icons.close_rounded, color: Color(0xFF475569), size: 20),
        ),
      ],
    );
  }
}

class InformEventDialogFooter extends StatelessWidget {
  final int step;
  final bool isEmergencySos;
  final bool isSubmitting;
  final bool isLocating;
  final VoidCallback onBack;
  final VoidCallback onPrimary;

  const InformEventDialogFooter({
    super.key,
    required this.step,
    required this.isEmergencySos,
    required this.isSubmitting,
    required this.isLocating,
    required this.onBack,
    required this.onPrimary,
  });

  @override
  Widget build(BuildContext context) {
    final ctaColor = step == 1 && isEmergencySos ? AppTokens.p1Fill : AppTokens.royalBlueAccent;
    final ctaLabel = step == 0
        ? 'Lanjut'
        : (isSubmitting ? 'Mengirim...' : (isEmergencySos ? 'Set Emergency' : 'Kirim Event'));
    return Row(
      children: [
        if (step == 1) ...[
          Expanded(
            child: OutlinedButton(
              key: const Key('inform_event_back_btn'),
              onPressed: isSubmitting ? null : onBack,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTokens.navyCanvasTop,
                side: const BorderSide(color: AppTokens.controlBorder),
                minimumSize: const Size(44, 46),
              ),
              child: const Text('Kembali', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          flex: 2,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              boxShadow: const [BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 2.5))],
            ),
            child: FilledButton(
              key: const Key('inform_event_primary_btn'),
              onPressed: isSubmitting || isLocating ? null : onPrimary,
              style: FilledButton.styleFrom(
                backgroundColor: ctaColor,
                foregroundColor: Colors.white,
                minimumSize: const Size(44, 46),
              ),
              child: Text(ctaLabel, style: const TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w800)),
            ),
          ),
        ),
      ],
    );
  }
}

class InformEventErrorBanner extends StatelessWidget {
  final String message;
  const InformEventErrorBanner({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    const baseStyle = TextStyle(fontFamily: 'Arial', fontSize: 12, color: Color(0xFF991B1B), fontWeight: FontWeight.w400);
    final match = RegExp(r'^(Anda sudah memiliki laporan aktif \()([A-Za-z0-9_-]+)(\)\..*)$').firstMatch(message);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        liveRegion: true,
        child: match == null
            ? Text(message, style: baseStyle)
            : Text.rich(
                TextSpan(
                  style: baseStyle,
                  children: [
                    TextSpan(text: match.group(1)),
                    TextSpan(text: match.group(2), style: const TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: match.group(3)),
                  ],
                ),
              ),
      ),
    );
  }
}
