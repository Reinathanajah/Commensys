import '../../screens/auth/auth_input_security.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';

const int kReportReasonMaxLength = 200;

class ReportableAccountEntry {
  final String id;
  final String username;
  final String displayName;
  final String? avatarData;

  const ReportableAccountEntry({
    required this.id,
    required this.username,
    this.displayName = '',
    this.avatarData,
  });

  String get effectiveDisplayName {
    final trimmed = displayName.trim();
    return trimmed.isNotEmpty ? trimmed : username;
  }
}

class AccountReportSubmitResult {
  final bool ok;
  final String? error;
  final Map<String, dynamic>? response;
  const AccountReportSubmitResult({required this.ok, this.error, this.response});
}

class ReportDirectoryFetchResult {
  final List<ReportableAccountEntry> entries;
  final String? error;
  const ReportDirectoryFetchResult({this.entries = const [], this.error});
}

String normalizeReportUsernameQuery(String raw) {
  final stripped = raw.trim().replaceFirst(RegExp(r'^@+'), '');
  if (AuthInputSecurity.hasUnsafePayload(stripped)) return '';
  return stripped.replaceAll(RegExp(r'[^a-zA-Z0-9._\-]'), '');
}

List<ReportableAccountEntry> filterReportableUsernames(
  List<ReportableAccountEntry> accounts,
  String rawQuery,
) {
  final rawLower = rawQuery.trim().toLowerCase();
  final q = normalizeReportUsernameQuery(rawQuery).toLowerCase();
  if (q.isEmpty && rawLower.isEmpty) return accounts;
  return accounts.where((item) {
    if (q.isNotEmpty && item.username.toLowerCase().contains(q)) return true;
    final displayLower = item.effectiveDisplayName.toLowerCase();
    return (rawLower.isNotEmpty && displayLower.contains(rawLower)) ||
        (q.isNotEmpty && displayLower.replaceAll(RegExp(r'\s+'), '').contains(q));
  }).toList();
}

ReportableAccountEntry? resolveMatchingReportableEntry(
  List<ReportableAccountEntry> accounts,
  String username,
) {
  final target = normalizeReportUsernameQuery(username).toLowerCase();
  if (target.isEmpty) return null;
  for (final entry in accounts) {
    if (entry.username.toLowerCase() == target) return entry;
  }
  return null;
}

Future<ReportDirectoryFetchResult> fetchReportableUsernamesWithStatus({
  required ApiClient? apiClient,
  required String authorizationHeader,
}) async {
  final auth = authorizationHeader.trim();
  if (auth.isEmpty) return const ReportDirectoryFetchResult();
  try {
    final client = apiClient ?? ApiClient();
    final rows = await client.fetchUsersDirectory(authorizationHeader: auth);
    final seen = <String>{};
    final out = <ReportableAccountEntry>[];
    for (final row in rows) {
      if (row['is_self'] == true) continue;
      final uname = normalizeReportUsernameQuery('${row['username'] ?? ''}');
      if (uname.isEmpty || !seen.add(uname.toLowerCase())) continue;
      final rawAvatar = row['avatar_data']?.toString().trim();
      out.add(ReportableAccountEntry(
        id: '${row['id'] ?? ''}'.trim(), username: uname, displayName: '${row['display_name'] ?? ''}'.trim(),
        avatarData: (rawAvatar != null && rawAvatar.isNotEmpty) ? rawAvatar : null,
      ));
    }
    return ReportDirectoryFetchResult(entries: out);
  } on ApiHttpException catch (e) {
    recordHandledError('AccountReportDir', e);
    return ReportDirectoryFetchResult(error: extractReadableApiError(e, fallback: 'Gagal memuat daftar akun.'));
  } on Exception catch (e) {
    recordHandledError('AccountReportDir', e);
    return ReportDirectoryFetchResult(error: extractReadableApiError(e, fallback: 'Gagal memuat daftar akun. Ketuk untuk coba lagi.'));
  }
}

Future<AccountReportSubmitResult> submitAccountAbuseReport({
  required String target,
  required String reason,
  String? targetUserId,
  String? incidentId,
  required String authHeader,
  ApiClient? apiClient,
  AuthSessionService? authSession,
}) async {
  final cleanTarget = normalizeReportUsernameQuery(target);
  final cleanReason = reason.trim();
  if (cleanTarget.isEmpty || AuthInputSecurity.hasUnsafePayload(target)) {
    return const AccountReportSubmitResult(ok: false, error: 'Pilih username akun dari daftar.');
  }
  if (cleanReason.length < 10 || cleanReason.length > kReportReasonMaxLength || AuthInputSecurity.hasUnsafePayload(cleanReason)) {
    return const AccountReportSubmitResult(ok: false, error: 'Alasan pelaporan harus 10 hingga 200 karakter aman.');
  }
  if (authHeader.isEmpty) {
    return const AccountReportSubmitResult(ok: false, error: 'Silakan masuk terlebih dahulu untuk melaporkan akun.');
  }
  try {
    final client = apiClient ?? authSession?.api ?? ApiClient();
    final res = await client.submitAccountReport(
      targetIdentifier: cleanTarget, reason: cleanReason, targetUserId: targetUserId,
      incidentId: incidentId, authorizationHeader: authHeader,
    );
    return AccountReportSubmitResult(ok: true, response: res);
  } on ApiHttpException catch (e) {
    recordHandledError('AccountReportSubmit', e);
    return AccountReportSubmitResult(ok: false, error: extractReadableApiError(e, fallback: 'Gagal terhubung ke server.'));
  } on Exception catch (e) {
    recordHandledError('AccountReportSubmit', e);
    return AccountReportSubmitResult(ok: false, error: extractReadableApiError(e, fallback: 'Gagal terhubung ke server.'));
  }
}
