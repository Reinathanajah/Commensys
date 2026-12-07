import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import '../home_dashed_box.dart';

/// Empty dashed-border box when no events exist, or status card while loading/errored.
class HomeTicketEmptyOrStatusCard extends StatelessWidget {
  final bool isLoading;
  final bool animateSpinner;
  final String? errorMessage;
  final VoidCallback onRefresh;
  final VoidCallback? onOpenForm;

  const HomeTicketEmptyOrStatusCard({
    super.key,
    required this.isLoading,
    required this.animateSpinner,
    this.errorMessage,
    required this.onRefresh,
    this.onOpenForm,
  });

  @override
  Widget build(BuildContext context) {
    if (!isLoading && errorMessage == null) {
      return Semantics(
        label: 'Belum ada tiket masuk',
        child: const HomeDashedBox(
          key: Key('home_empty_dashed_box'),
          child: SizedBox(height: 108, width: double.infinity),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTokens.surfaceIceTint,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTokens.cardBorderSoft, width: 1.2),
      ),
      child: isLoading
          ? Semantics(
              liveRegion: true,
              container: true,
              child: Row(children: [
                TickerMode(enabled: animateSpinner, child: const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.royalBlueAccent))),
                const SizedBox(width: 10),
                const Expanded(child: Text('Memuat tiket masuk...', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13, fontWeight: FontWeight.w700))),
              ]),
            )
          : Semantics(
              liveRegion: true,
              container: true,
              child: Row(children: [
                Expanded(child: Text(errorMessage!, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.p1Text, fontSize: 12.5, fontWeight: FontWeight.w600))),
                TextButton(onPressed: onRefresh, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Coba lagi', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700))),
              ]),
            ),
    );
  }
}
