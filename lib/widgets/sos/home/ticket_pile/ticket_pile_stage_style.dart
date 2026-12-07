import 'package:flutter/material.dart';

class TicketStageStyle {
  final String label;
  final Color color;
  final double progress;
  final bool isFinished;
  final bool showProgressBar;

  const TicketStageStyle({
    required this.label,
    required this.color,
    required this.progress,
    this.isFinished = false,
    this.showProgressBar = false,
  });
}

/// Maps incident lifecycle stage into strict ordered state colors (without status progress bars).
TicketStageStyle resolveTicketStageStyle(String status) {
  final norm = status.trim().toLowerCase();
  return switch (norm) {
    'queued_offline' => const TicketStageStyle(label: 'Menunggu jaringan', color: Color(0xFFB42318), progress: 0.25),
    'acknowledged' => const TicketStageStyle(label: 'Broadcasting', color: Color(0xFFC2410C), progress: 0.40),
    'triaged' => const TicketStageStyle(label: 'Broadcasting', color: Color(0xFFC2410C), progress: 0.52),
    'broadcast' => const TicketStageStyle(label: 'Broadcasting', color: Color(0xFFC2410C), progress: 0.64),
    'offered' => const TicketStageStyle(label: 'Offered', color: Color(0xFF15803D), progress: 0.78),
    'accepted' => const TicketStageStyle(label: 'Offered', color: Color(0xFF15803D), progress: 0.90),
    'resolved' || 'cancelled' || 'closed' => const TicketStageStyle(
        label: 'Finished', color: Color(0xFF1D4ED8), progress: 1.0, isFinished: true,
      ),
    _ => const TicketStageStyle(label: 'Broadcasting', color: Color(0xFFC2410C), progress: 0.35),
  };
}

/// Normalizes curated ticket summaries so all-caps labels and legacy seed suffixes never leak.
String formatCuratedSummary(String raw) {
  final trimmed = raw.trim().replaceFirst(RegExp(r'\s*·\s*Lokasi\s+\d+(?:\.\d+)?\s*$'), '').trim();
  if (trimmed.isEmpty) return 'Kejadian komunitas';
  final hasLetters = trimmed.toUpperCase() != trimmed.toLowerCase();
  if (hasLetters && trimmed == trimmed.toUpperCase()) {
    final lower = trimmed.toLowerCase();
    return '${lower[0].toUpperCase()}${lower.substring(1)}';
  }
  return trimmed;
}
