String generateSuggestedDisplayName({
  String? displayName,
  String? username,
  String? email,
}) {
  final rawDisplay = (displayName ?? '').trim();
  final rawUser = (username ?? '').trim();
  final rawEmail = (email ?? '').trim();
  final emailPrefix = rawEmail.contains('@') ? rawEmail.split('@').first.trim() : '';

  String seed = '';
  if (rawDisplay.isNotEmpty && !rawDisplay.contains('@')) {
    seed = rawDisplay;
  } else if (rawUser.isNotEmpty && !rawUser.contains('@')) {
    seed = rawUser;
  } else if (emailPrefix.isNotEmpty) {
    seed = emailPrefix;
  } else {
    seed = rawDisplay.isNotEmpty ? rawDisplay : rawUser;
  }
  if (seed.isEmpty) return '';

  final splitCamel = seed.replaceAllMapped(
    RegExp(r'([a-z])([A-Z])'),
    (m) => '${m.group(1)} ${m.group(2)}',
  );
  final normalized = splitCamel
      .replaceAll(RegExp(r'[._\-+]+'), ' ')
      .replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (normalized.isEmpty) return '';

  final words = normalized.split(' ').where((w) => w.isNotEmpty).map((word) {
    final lower = word.toLowerCase();
    return '${lower[0].toUpperCase()}${lower.substring(1)}';
  }).join(' ');

  return words.length <= 50 ? words : words.substring(0, 50).trim();
}
