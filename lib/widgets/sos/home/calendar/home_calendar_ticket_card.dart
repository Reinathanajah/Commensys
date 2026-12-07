import 'package:flutter/material.dart';

import 'home_calendar_models.dart';

String _formatSentenceCase(String raw) {
  final clean = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (clean.isEmpty) return clean;
  final hasUpper = clean.contains(RegExp(r'[A-Z]'));
  if (hasUpper && clean == clean.toUpperCase() && clean.length > 1) {
    return '${clean[0].toUpperCase()}${clean.substring(1).toLowerCase()}';
  }
  return clean;
}

class HomeCalendarTicketCard extends StatelessWidget {
  final HomeCalendarItem item;
  final VoidCallback? onTap;
  const HomeCalendarTicketCard({super.key, required this.item, this.onTap});

  @override
  Widget build(BuildContext context) {
    final eventTitle = _formatSentenceCase(item.title.isNotEmpty ? item.title : 'Event komunitas');
    final explanation = _formatSentenceCase(item.briefExplanation);
    final timeLabel = item.timeWib.trim().toLowerCase();
    final headlineSpans = item.isRequest
        ? <TextSpan>[
            const TextSpan(text: 'Me-', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w400)),
            const TextSpan(text: 'Request', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w400)),
            const TextSpan(text: ' pada ', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w400)),
            TextSpan(text: eventTitle, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700)),
          ]
        : <TextSpan>[
            const TextSpan(text: 'Volunteering', style: TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w400)),
            const TextSpan(text: ' pada ', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w400)),
            TextSpan(text: eventTitle, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700)),
          ];

    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text.rich(
                  TextSpan(
                    style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 13, fontWeight: FontWeight.w400, height: 1.35),
                    children: headlineSpans,
                  ),
                ),
                if (explanation.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(explanation, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 12, fontWeight: FontWeight.w400, height: 1.3)),
                ],
                const SizedBox(height: 3),
                Text(timeLabel, style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 11.5, fontWeight: FontWeight.w400, fontFeatures: [FontFeature.tabularFigures()])),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
