const Map<String, String> _categoryPrefixes = {
  'facility': 'FAS',
  'fasilitas': 'FAS',
  'infrastructure': 'FAS',
  'medical': 'MED',
  'medis': 'MED',
  'fire': 'KEB',
  'kebakaran': 'KEB',
  'security': 'KEA',
  'keamanan': 'KEA',
  'accident': 'KEC',
  'traffic': 'KEC',
  'kecelakaan': 'KEC',
  'sos': 'DAR',
  'emergency': 'DAR',
  'critical': 'DAR',
  'darurat': 'DAR',
  'other': 'LAI',
  'lainnya': 'LAI',
};

final RegExp _canonicalTicketCodeRe = RegExp(r'^[A-Z]{3}\d{4}[A-Z]{2}$');
final RegExp _nonLettersRe = RegExp(r'[^A-Za-z]+');

String _resolveCategoryPrefix(String category) {
  final clean = category.trim();
  final mapped = _categoryPrefixes[clean.toLowerCase()];
  if (mapped != null) return mapped;
  final letters = clean.replaceAll(_nonLettersRe, '').toUpperCase();
  if (letters.isEmpty) return 'INS';
  return letters.padRight(3, 'S').substring(0, 3);
}

String _resolveDisplaySuffix(String displayName) {
  final letters = displayName.trim().replaceAll(_nonLettersRe, '').toUpperCase();
  if (letters.isEmpty) return 'WG';
  return letters.padRight(2, 'X').substring(0, 2);
}

String _deterministicFourDigits(String rawId) {
  var hash = 0x811c9dc5;
  for (final unit in rawId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return (hash % 10000).toString().padLeft(4, '0');
}

/// Normalizes any incident identifier into canonical `CCC1234XX` form (e.g. `FAS1827RE`).
String formatNormalizedTicketCode(
  String rawId, {
  String category = '',
  String displayName = '',
}) {
  final upper = rawId.trim().replaceAll('-', '').toUpperCase();
  if (_canonicalTicketCodeRe.hasMatch(upper)) return upper;
  final prefix = _resolveCategoryPrefix(category);
  final digits = _deterministicFourDigits(rawId.isEmpty ? '$category:$displayName' : rawId);
  final suffix = _resolveDisplaySuffix(displayName);
  return '$prefix$digits$suffix';
}
