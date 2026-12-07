import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../config/startup_timeout.dart';
import 'auth_session_model.dart';
import 'session_storage_adapter.dart';

class SessionVerifyOutcome {
  final bool invalidated;
  final AuthSession? updatedSession;

  const SessionVerifyOutcome._({required this.invalidated, this.updatedSession});
  const SessionVerifyOutcome.keep([AuthSession? session]) : this._(invalidated: false, updatedSession: session);
  const SessionVerifyOutcome.reject() : this._(invalidated: true);
}

/// Returns true only when [token] is a standard 3-segment JWT whose JSON `exp`
/// claim has elapsed; ignores opaque mock tokens used inside unit tests.
bool isJwtTokenExpired(String token, {DateTime? now}) {
  final parts = token.split('.');
  if (parts.length != 3) return false;
  try {
    final normalized = base64Url.normalize(parts[1]);
    final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
    if (decoded is! Map) return false;
    final exp = decoded['exp'];
    if (exp is! num) return false;
    final nowEpochS = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    return nowEpochS >= exp.toInt() - 5;
  } on FormatException catch (err) {
    ignoreExpectedCleanup('SessionJwt', err);
    return false;
  }
}

/// Forces an unauthenticated start at the Commensys Intro when opened via `/auth`
/// or explicit query reset flags (`?intro=1`, `?fresh=1`, `?logout=1`) on Web.
bool shouldForceIntroFromWebUrl([Uri? baseUri]) {
  if (!kIsWeb && baseUri == null) return false;
  final uri = baseUri ?? Uri.base;
  final path = uri.path;
  final q = uri.queryParameters;
  return path == '/auth' || q.containsKey('intro') || q.containsKey('fresh') || q.containsKey('logout');
}

/// Validates a locally restored session against `/api/auth/me` without blocking offline startup.
Future<SessionVerifyOutcome> verifyRestoredSessionWithBackend(
  ApiClient api,
  AuthSession restored,
) async {
  try {
    final me = await runWithStartupTimeout(
      api.fetchCurrentUser(authorizationHeader: restored.authorizationHeader),
      const Duration(milliseconds: 2500),
    );
    if (me['id'] != null) {
      final survey = me['survey'] is Map ? Map<String, dynamic>.from(me['survey'] as Map) : null;
      return SessionVerifyOutcome.keep(restored.copyWithUserMap(me, survey: survey));
    }
    return const SessionVerifyOutcome.keep();
  } on ApiHttpException catch (err) {
    recordHandledError('SessionVerify', err);
    if (err.statusCode == 401) return const SessionVerifyOutcome.reject();
    return const SessionVerifyOutcome.keep();
  } on Exception catch (err) {
    recordHandledError('SessionVerify', err);
    return const SessionVerifyOutcome.keep();
  }
}

/// Restores, decodes, checks JWT expiration, and optionally validates the session with backend.
Future<AuthSession?> restoreAndValidateStoredSession({
  required ApiClient api,
  required SessionStorageAdapter storage,
  bool skipRemoteVerify = false,
  Uri? webUriOverride,
}) async {
  if (shouldForceIntroFromWebUrl(webUriOverride)) {
    await storage.deleteRaw();
    return null;
  }
  final raw = await storage.readRaw();
  if (raw == null || raw.isEmpty) return null;
  try {
    var restored = AuthSession.fromApiPayload(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    if (restored.accessToken.isEmpty || restored.shouldPromptSurvey || isJwtTokenExpired(restored.accessToken)) {
      await storage.deleteRaw();
      return null;
    }
    if (!skipRemoteVerify) {
      final outcome = await verifyRestoredSessionWithBackend(api, restored);
      if (outcome.invalidated) {
        await storage.deleteRaw();
        return null;
      }
      if (outcome.updatedSession != null) {
        restored = outcome.updatedSession!;
        unawaited(storage.writeRaw(jsonEncode(restored.toMap())));
      }
    }
    return restored;
  } on FormatException catch (err) {
    recordHandledError('SessionRestore', err);
    await storage.deleteRaw();
    return null;
  } on TypeError catch (err) {
    recordHandledError('SessionRestore', err);
    await storage.deleteRaw();
    return null;
  } on Exception catch (err) {
    recordHandledError('SessionRestore', err);
    await storage.deleteRaw();
    return null;
  }
}
