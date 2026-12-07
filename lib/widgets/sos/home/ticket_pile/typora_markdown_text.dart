import 'package:flutter/material.dart';

import '../../../../models/incident.dart';
import 'laya_confidence_ring.dart';

const List<String> _englishCategoryTerms = [
  'medical', 'facility', 'fire', 'security', 'traffic', 'accident', 'emergency', 'critical', 'other',
];

String sanitizeLayaRationale(String? raw) {
  var text = (raw ?? '').trim();
  text = text.replaceFirst(RegExp(r'^fallback\s+heuristik\s*(\([^)]*\))?\s*:?\s*', caseSensitive: false), '');
  text = text.replaceAll(RegExp(r'\(\s*laya_error:[^)]*\)', caseSensitive: false), '');
  text = text.replaceAll(RegExp(r'\s*[·•]\s*P[1-4]\b'), '').trim();
  if (text.isEmpty) return 'Analisis triase siap sebagai referensi respons.';
  final first = text[0].toUpperCase();
  text = '$first${text.substring(1)}';
  for (final word in _englishCategoryTerms) {
    text = text.replaceAllMapped(RegExp('(?<!\\*)\\b($word)\\b(?!\\*)', caseSensitive: false), (m) => '*${m[1]!.toLowerCase()}*');
  }
  return text;
}

/// Typora-styled Markdown text renderer preserving clean editorial typography in pure black.
class TyporaMarkdownText extends StatelessWidget {
  final String markdown;
  const TyporaMarkdownText({super.key, required this.markdown});

  List<TextSpan> _parseInline(String line, TextStyle base) {
    final spans = <TextSpan>[];
    final pattern = RegExp(r'(\*\*[^*]+\*\*|\*[^*]+\*|`[^`]+`)');
    var idx = 0;
    for (final match in pattern.allMatches(line)) {
      if (match.start > idx) spans.add(TextSpan(text: line.substring(idx, match.start), style: base));
      final tok = match.group(0)!;
      if (tok.startsWith('**')) {
        spans.add(TextSpan(text: tok.substring(2, tok.length - 2), style: base.copyWith(fontWeight: FontWeight.w700)));
      } else if (tok.startsWith('*')) {
        spans.add(TextSpan(text: tok.substring(1, tok.length - 1), style: base.copyWith(fontStyle: FontStyle.italic)));
      } else {
        spans.add(TextSpan(text: tok.substring(1, tok.length - 1), style: base.copyWith(fontFamily: 'monospace', fontSize: 12)));
      }
      idx = match.end;
    }
    if (idx < line.length) spans.add(TextSpan(text: line.substring(idx), style: base));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    const bodyStyle = TextStyle(fontFamily: 'Arial', fontSize: 13.2, color: Colors.black, height: 1.55, fontWeight: FontWeight.w400);
    const headingStyle = TextStyle(fontFamily: 'Arial', fontSize: 14, color: Colors.black, height: 1.4, fontWeight: FontWeight.w700);
    final lines = markdown.split('\n').map((l) => l.trimRight()).where((l) => l.isNotEmpty).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < lines.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          _buildBlock(lines[i], bodyStyle, headingStyle),
        ],
      ],
    );
  }

  Widget _buildBlock(String line, TextStyle body, TextStyle heading) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('### ') || trimmed.startsWith('## ')) {
      final content = trimmed.replaceFirst(RegExp(r'^#{2,3}\s+'), '');
      return Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 2),
        child: RichText(text: TextSpan(children: _parseInline(content, heading))),
      );
    }
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
      final content = trimmed.substring(2).trimLeft();
      return Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('•  ', style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 13.2, height: 1.55, fontWeight: FontWeight.w700)),
          Expanded(child: RichText(text: TextSpan(children: _parseInline(content, body)))),
        ]),
      );
    }
    return RichText(text: TextSpan(children: _parseInline(trimmed, body)));
  }
}

/// Editorial Typora white-paper Laya AI notes + centered Admin Web animated confidence ring.
class TyporaLayaNotesView extends StatelessWidget {
  final Incident incident;
  final bool animateSpinner;
  const TyporaLayaNotesView({super.key, required this.incident, required this.animateSpinner});

  @override
  Widget build(BuildContext context) {
    final status = incident.triageStatus.toLowerCase();
    if (status == 'pending') {
      return KeyedSubtree(
        key: const Key('laya-triage-loading'),
        child: Row(children: [
          TickerMode(enabled: animateSpinner, child: const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black87))),
          const SizedBox(width: 8),
          const Expanded(child: Text('Memuat analisis Laya AI... (tetap bisa diambil)', style: TextStyle(fontFamily: 'Arial', fontSize: 12.5, color: Colors.black87))),
        ]),
      );
    }
    final advice = incident.layaAdvice;
    final subtitle = status == 'fallback' ? 'Heuristik Lokal' : (status == 'reviewed' ? 'Terverifikasi Admin' : 'Laya AI');
    final conf = incident.aiConfidence ?? (advice?['confidence'] as num?)?.toDouble();
    final cleanMd = sanitizeLayaRationale(incident.aiRationale ?? advice?['rationale'] as String?);

    return Column(
      key: const Key('laya-triage-result'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(subtitle, style: const TextStyle(fontFamily: 'Arial', fontSize: 14, fontWeight: FontWeight.w700, color: Colors.black, height: 1.35)),
        const SizedBox(height: 4),
        Container(height: 1, color: const Color(0xFFE2E8F0)),
        const SizedBox(height: 8),
        Container(
          key: const Key('laya_ai_rationale_box'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: const Color(0xFFEAF3FF), borderRadius: BorderRadius.circular(12)),
          child: TyporaMarkdownText(markdown: cleanMd),
        ),
        const SizedBox(height: 14),
        LayaConfidenceRing(confidence: conf),
      ],
    );
  }
}
