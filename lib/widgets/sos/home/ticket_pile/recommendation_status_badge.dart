import 'package:flutter/material.dart';

import '../../../../models/incident.dart';
import '../../../../theme/app_tokens.dart';

typedef PriorityBadgeStyle = ({String label, Color color});

/// Maps raw P1-P4 / text priority into borderless white-text badge colors (WCAG AA >= 4.5:1).
PriorityBadgeStyle resolveTicketPriorityBadge(String rawUrgency) => switch (rawUrgency.trim().toUpperCase()) {
      'P1' || 'EMERGENCY' || 'CRITICAL' || 'DARURAT' => (label: 'Darurat', color: const Color(0xFFDC2626)),
      'P2' || 'URGENT' || 'MODERATE' || 'HIGH' => (label: 'Moderate', color: const Color(0xFFC94A0A)),
      'P3' || 'NORMAL' || 'MEDIUM' => (label: 'Normal', color: const Color(0xFF188642)),
      _ => (label: 'Lainnya', color: const Color(0xFF64748B)),
    };

/// Borderless recommendation status, spectrum confidence bar without numeric text, and priority badge below.
class TicketRecommendationBadgeBar extends StatelessWidget {
  final Incident incident;

  const TicketRecommendationBadgeBar({super.key, required this.incident});

  static const Color _notRecommendedGrey = Color(0xFF64748B);

  double? _resolveScore() {
    final raw = incident.surveyMatch?['score'];
    if (raw is! num) return null;
    final val = raw.toDouble();
    if (val.isNaN || val.isInfinite) return null;
    return val.clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final score = _resolveScore();
    final isRecommended = score != null && score > 0.40 && !incident.isExcludedByPreference;
    final badgeColor = isRecommended ? AppTokens.royalBlueAccent : _notRecommendedGrey;
    final labelText = isRecommended ? 'Recommended' : 'Not Recommended';
    final priority = resolveTicketPriorityBadge(incident.urgency);
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _MiniStatusPill(badgeKey: const Key('ticket_detail_recommendation_badge'), label: labelText, color: badgeColor),
              if (score != null) ...[
                const SizedBox(height: 5),
                Semantics(
                  label: 'Tingkat kesesuaian model ${(score * 100).round()} persen',
                  value: '${(score * 100).round()}%',
                  child: _MiniSpectrumProgressBar(fraction: score, disableAnim: disableAnim),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        _MiniStatusPill(badgeKey: const Key('ticket_detail_priority_badge'), label: priority.label, color: priority.color),
      ],
    );
  }
}

class _MiniStatusPill extends StatelessWidget {
  final Key badgeKey;
  final String label;
  final Color color;
  const _MiniStatusPill({required this.badgeKey, required this.label, required this.color});

  @override
  Widget build(BuildContext context) => Container(
    key: badgeKey,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

class _MiniSpectrumProgressBar extends StatelessWidget {
  final double fraction;
  final bool disableAnim;

  const _MiniSpectrumProgressBar({required this.fraction, required this.disableAnim});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('ticket_detail_recommendation_bar'),
      height: 5,
      decoration: BoxDecoration(
        color: const Color(0xFFE2E8F0),
        borderRadius: BorderRadius.circular(999),
      ),
      child: TweenAnimationBuilder<double>(
        duration: disableAnim ? Duration.zero : const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        tween: Tween<double>(begin: 0.0, end: fraction),
        builder: (_, val, __) => CustomPaint(
          painter: _SpectrumBarPainter(fraction: val.clamp(0.0, 1.0)),
          size: const Size(double.infinity, 5),
        ),
      ),
    );
  }
}

class _SpectrumBarPainter extends CustomPainter {
  final double fraction;
  const _SpectrumBarPainter({required this.fraction});

  @override
  void paint(Canvas canvas, Size size) {
    if (fraction <= 0.001 || size.width <= 0) return;
    final track = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(999));
    canvas.save();
    canvas.clipRRect(track);
    final fillRect = Rect.fromLTWH(0, 0, size.width * fraction, size.height);
    final paint = Paint()
      ..shader = const LinearGradient(
        colors: [
          Color(0xFFB42318),
          Color(0xFFEA580C),
          Color(0xFFEAB308),
          Color(0xFF16A34A),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(fillRect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SpectrumBarPainter oldDelegate) => oldDelegate.fraction != fraction;
}
