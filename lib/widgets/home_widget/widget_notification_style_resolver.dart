import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';
import '../../theme/app_tokens.dart';

typedef AppSemanticLabelColor = ({String label, Color color});

const List<String> _idShortMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
];

const Map<String, String> _idCategories = {
  'facility': 'Fasilitas',
  'fasilitas': 'Fasilitas',
  'infrastructure': 'Fasilitas',
  'medical': 'Medis',
  'medis': 'Medis',
  'fire': 'Kebakaran',
  'kebakaran': 'Kebakaran',
  'security': 'Keamanan',
  'keamanan': 'Keamanan',
  'traffic': 'Kecelakaan',
  'accident': 'Kecelakaan',
  'kecelakaan': 'Kecelakaan',
  'sos': 'Darurat',
  'emergency': 'Darurat',
  'darurat': 'Darurat',
  'other': 'Lainnya',
  'lainnya': 'Lainnya',
};

/// Resolves event status labels & colors matching App (`ticket_pile_stage_style.dart`) with WCAG AA >= 4.5:1 on #DBEAFE.
AppSemanticLabelColor resolveAppStatusDisplay(String rawStatus) =>
    switch (rawStatus.trim().toLowerCase()) {
      'queued_offline' => (label: 'Menunggu Jaringan', color: const Color(0xFFB42318)),
      'acknowledged' => (label: 'Acknowledged', color: const Color(0xFFB33807)),
      'triaged' => (label: 'Triaged', color: const Color(0xFFB33807)),
      'broadcast' || 'broadcasting' => (label: 'Broadcasting', color: const Color(0xFFB33807)),
      'offered' => (label: 'Offered', color: const Color(0xFF147236)),
      'accepted' || 'responded' => (label: 'Accepted', color: const Color(0xFF147236)),
      'resolved' || 'closed' || 'finished' => (label: 'Finished', color: const Color(0xFF1D4ED8)),
      'cancelled' || 'purged' => (label: 'Cancelled', color: const Color(0xFFB42318)),
      _ => (label: rawStatus.trim().isEmpty ? 'Broadcasting' : rawStatus.trim(), color: const Color(0xFFB33807)),
    };

/// Resolves triage/urgency labels & colors matching App (`recommendation_status_badge.dart`) with WCAG AA >= 4.5:1 on #DBEAFE.
AppSemanticLabelColor resolveAppTriageDisplay(String rawUrgency) =>
    switch (rawUrgency.trim().toUpperCase()) {
      'P1' || 'EMERGENCY' || 'CRITICAL' || 'DARURAT' => (label: 'Darurat (P1)', color: const Color(0xFFB42318)),
      'P2' || 'URGENT' || 'HIGH' => (label: 'Urgent (P2)', color: const Color(0xFFB33807)),
      'P3' || 'MODERATE' || 'NORMAL' || 'MEDIUM' => (label: 'Moderate (P3)', color: const Color(0xFF147236)),
      'P4' || 'LOW' || 'LAINNYA' => (label: 'Normal (P4)', color: const Color(0xFF475569)),
      _ => (label: rawUrgency.trim().isEmpty ? 'Moderate (P3)' : rawUrgency.trim(), color: const Color(0xFF475569)),
    };

/// Resolves category display & bold color matching App cards (`HomeTicketFrontCard` & `TicketDetailHeaderRow`).
AppSemanticLabelColor resolveAppCategoryDisplay(String rawCategory, String rawUrgency) {
  final clean = rawCategory.trim();
  final label = clean.isEmpty
      ? 'Insiden'
      : (_idCategories[clean.toLowerCase()] ?? '${clean[0].toUpperCase()}${clean.substring(1)}');
  final urg = rawUrgency.trim().toUpperCase();
  final isEmerg = urg.contains('P1') || urg == 'EMERGENCY' || urg == 'CRITICAL' || urg == 'DARURAT';
  return (label: label, color: isEmerg ? AppTokens.p1Fill : AppTokens.navyCanvasMid);
}

/// Resolves recommendation match percentage color following prevailing Laya triage (AA-verified on #DBEAFE).
Color resolveRecommendationPercentColor(String rawTriage, int matchPercent) {
  final urg = rawTriage.trim().toUpperCase();
  if (urg.isNotEmpty) {
    if (urg == 'P1' || urg == 'EMERGENCY' || urg == 'CRITICAL' || urg == 'DARURAT') return const Color(0xFFB42318);
    if (urg == 'P2' || urg == 'URGENT' || urg == 'HIGH') return const Color(0xFFB33807);
    if (urg == 'P3' || urg == 'MODERATE' || urg == 'NORMAL' || urg == 'MEDIUM') return const Color(0xFF147236);
    if (urg == 'P4' || urg == 'LOW' || urg == 'LAINNYA') return const Color(0xFF475569);
  }
  if (matchPercent < 25) return const Color(0xFFB42318);
  if (matchPercent < 50) return const Color(0xFFB33807);
  if (matchPercent < 75) return const Color(0xFF147236);
  return AppTokens.royalBlueAccent;
}

/// Formats publish time in the user's precise timezone strictly WITHOUT any "WIB" suffix.
String formatPublishedNoWib(String rawIso, {int? tzOffsetMinutes}) {
  final dt = DateTime.tryParse(rawIso.trim());
  if (dt == null) return '-';
  final wall = WidgetNotificationMessage.toDisplayWallClock(dt, tzOffsetMinutes: tzOffsetMinutes);
  final mon = _idShortMonths[(wall.month - 1).clamp(0, 11)];
  final hh = wall.hour.toString().padLeft(2, '0');
  final mm = wall.minute.toString().padLeft(2, '0');
  return '${wall.day.toString().padLeft(2, '0')} $mon ${wall.year}, $hh:$mm';
}

/// Formats airing elapsed duration clearly in Indonesian.
String formatElapsedAiring(int seconds) {
  final clean = seconds < 0 ? 0 : seconds;
  final days = clean ~/ 86400;
  final hours = (clean % 86400) ~/ 3600;
  final mins = (clean % 3600) ~/ 60;
  final secs = clean % 60;
  final parts = <String>[
    if (days > 0) '$days hari',
    if (hours > 0) '$hours jam',
    if (mins > 0) '$mins mnt',
    if (secs > 0 || (days == 0 && hours == 0 && mins == 0)) '$secs dtk',
  ];
  return parts.join(' ');
}
