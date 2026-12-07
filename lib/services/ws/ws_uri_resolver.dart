import 'dart:convert';

import '../app_config.dart';
import '../app_error_logger.dart';

Uri resolveCoordinationWsUri({
  String? activeUrl,
  String? explicitUrl,
  String? authToken,
}) {
  final base = activeUrl ?? explicitUrl ?? AppConfig.wsUrlFor(AppConfig.baseUrl);
  final parsed = Uri.parse(base);
  final token = authToken?.trim();
  if (token == null || token.isEmpty) return parsed;
  final nextQuery = Map<String, String>.from(parsed.queryParameters);
  nextQuery['token'] = token;
  return parsed.replace(queryParameters: nextQuery);
}

Map<String, dynamic>? decodeCoordinationWsFrame(dynamic raw) {
  if (raw == null) return null;
  try {
    final decoded = raw is String ? jsonDecode(raw) : raw;
    if (decoded is Map) {
      final frame = Map<String, dynamic>.from(decoded);
      if (frame['type'] == 'pong') return null;
      return frame;
    }
  } on FormatException catch (err) {
    recordHandledError('WsFrameDecode', err);
  }
  return null;
}
