String resolveAuthenticatedAudioUrl(String url, {String? authorizationHeader}) {
  final trimmedAuth = authorizationHeader?.trim() ?? '';
  if (trimmedAuth.isEmpty) return url;
  final uri = Uri.tryParse(url);
  if (uri == null || uri.queryParameters.containsKey('token')) return url;
  String? bearerToken;
  if (trimmedAuth.toLowerCase().startsWith('bearer ')) {
    bearerToken = trimmedAuth.substring(7).trim();
  }
  if (bearerToken == null || bearerToken.isEmpty) return url;
  final nextParams = Map<String, String>.from(uri.queryParameters)..['token'] = bearerToken;
  return uri.replace(queryParameters: nextParams).toString();
}
