/// Compact non-bold relative elapsed time formatter for Profile "Last Event" timestamps.
/// Examples: "1m 2d 3h ago", "2d 3h ago", "4h ago", "18min ago", "just now".
String formatLastEventElapsed(String? isoTimestamp, {DateTime? now}) {
  final raw = (isoTimestamp ?? '').trim();
  if (raw.isEmpty) return '';
  final parsed = DateTime.tryParse(raw)?.toUtc();
  if (parsed == null) return '';
  final ref = (now ?? DateTime.now()).toUtc();
  final diff = ref.difference(parsed);
  if (diff.isNegative || diff.inMinutes < 1) return 'just now';

  final totalHours = diff.inHours;
  if (totalHours < 1) {
    return '${diff.inMinutes}min ago';
  }
  final totalDays = diff.inDays;
  final months = totalDays ~/ 30;
  final remDays = totalDays % 30;
  final remHours = totalHours % 24;

  final parts = <String>[
    if (months > 0) '${months}m',
    if (remDays > 0) '${remDays}d',
    if (remHours > 0) '${remHours}h',
  ];
  if (parts.isEmpty) return '1h ago';
  return '${parts.join(' ')} ago';
}
