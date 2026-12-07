import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../sos/home/ticket_pile/typora_markdown_text.dart';

/// Displays real-time Laya triage buffer while pending, or AI/fallback response once arrived.
class LayaTriageStatusBox extends StatelessWidget {
  final Incident incident;
  final bool documentStyle;

  const LayaTriageStatusBox({super.key, required this.incident, this.documentStyle = false});

  bool _shouldAnimateSpinner() => !WidgetsBinding.instance.runtimeType
      .toString()
      .contains('TestWidgetsFlutterBinding');

  @override
  Widget build(BuildContext context) {
    if (documentStyle) {
      return TyporaLayaNotesView(incident: incident, animateSpinner: _shouldAnimateSpinner());
    }
    final status = incident.triageStatus.toLowerCase();
    if (status == 'pending') {
      return Container(
        key: const Key('laya-triage-loading'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFFFBBF24).withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: const Color(0xFFFBBF24).withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: [
            TickerMode(
              enabled: _shouldAnimateSpinner(),
              child: const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFFFBBF24),
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Memuat analisis Laya AI... (tetap bisa diambil)',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFFDE68A),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final isFallback = status == 'fallback';
    final isReviewed = status == 'reviewed';
    final Color accent = isFallback
        ? const Color(0xFFFB923C)
        : (isReviewed ? const Color(0xFF38BDF8) : const Color(0xFF34D399));
    final String badgeLabel = isFallback
        ? 'Heuristik Lokal'
        : (isReviewed ? 'Terverifikasi Admin' : 'Laya AI');
    final advice = incident.layaAdvice;
    final conf =
        incident.aiConfidence ?? (advice?['confidence'] as num?)?.toDouble();
    final confPct = conf != null ? '${(conf * 100).round()}%' : null;
    final suggested =
        incident.aiSuggestedUrgency ?? advice?['suggested_urgency'] as String?;
    final rationale = incident.aiRationale ?? advice?['rationale'] as String?;
    final summaryText = (rationale != null && rationale.trim().isNotEmpty)
        ? rationale.trim()
        : 'Analisis triase siap sebagai referensi respons.';

    return Container(
      key: const Key('laya-triage-result'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                badgeLabel,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
              if (suggested != null) ...[
                const SizedBox(width: 6),
                Text(
                  '- $suggested',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ],
              if (confPct != null) ...[
                const Spacer(),
                Text(
                  confPct,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Text(
            summaryText,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: Colors.white.withValues(alpha: 0.9),
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
