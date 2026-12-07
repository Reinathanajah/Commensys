import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import '../../shell/domino_wave_text.dart';

/// Fullscreen countdown view with crisp non-glowing Commensys Civic framing
class SosCountdownOverlay extends StatelessWidget {
  final int countdownSeconds;
  final VoidCallback onAbort;

  const SosCountdownOverlay({
    super.key,
    required this.countdownSeconds,
    required this.onAbort,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppTokens.ribbonText.withValues(alpha: 0.62),
      child: Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 24),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          decoration: BoxDecoration(
            color: AppTokens.ribbonText.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTokens.borderCard, width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Crisp Countdown Ring (Zero neon glow)
              Container(
                width: 132,
                height: 132,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTokens.p1Fill.withValues(alpha: 0.12),
                  border: Border.all(
                    color: AppTokens.p1Fill,
                    width: 4,
                  ),
                ),
                child: Center(
                  child: Text(
                    '$countdownSeconds',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 60,
                      fontWeight: FontWeight.w900,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Semantics(
                liveRegion: true,
                container: true,
                child: const Text(
                  'MENGIRIM SINYAL DARURAT P1',
                  style: TextStyle(color: AppTokens.p1Fill, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.5),
                ),
              ),
              const SizedBox(height: 8),
              const DominoWaveText(
                text: 'Mengirim laporan SOS...',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 32),
              Semantics(
                button: true,
                label: 'Batalkan sinyal darurat SOS',
                child: InkWell(
                  onTap: onAbort,
                  borderRadius: BorderRadius.circular(14),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTokens.borderCard),
                      ),
                      child: const Text(
                        'BATALKAN SOS',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 1.4),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

