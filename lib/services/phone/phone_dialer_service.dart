String? sanitizeDialablePhone(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed == '-' || trimmed.toLowerCase().contains('x')) return null;
  if (RegExp(r'[^0-9+\-\s()]').hasMatch(trimmed)) return null;
  final compact = trimmed.replaceAll(RegExp(r'[\s\-()]'), '');
  if (!RegExp(r'^\+?[0-9]{5,18}$').hasMatch(compact)) return null;
  return compact;
}
