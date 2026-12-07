import '../../../models/incident.dart';
import '../../../services/auth_session_service.dart';

const List<String> indonesianMonths = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember',
];

String formatIndonesianDate(String? rawIso) {
  if (rawIso == null || rawIso.trim().isEmpty) return '-';
  final parsed = DateTime.tryParse(rawIso.trim());
  if (parsed == null) return '-';
  final local = parsed.toLocal();
  return '${local.day} ${indonesianMonths[local.month - 1]} ${local.year}';
}

class AccountDayActivity {
  final bool hasReport;
  final bool hasRespond;
  final List<String> entries;

  const AccountDayActivity({
    this.hasReport = false,
    this.hasRespond = false,
    this.entries = const [],
  });
}

class SosAccountStats {
  final int reportCount;
  final int respondCount;
  final Map<String, AccountDayActivity> activityByDate;

  const SosAccountStats({
    required this.reportCount,
    required this.respondCount,
    required this.activityByDate,
  });

  factory SosAccountStats.compute(
    AuthSession? session,
    List<Incident> incidents,
  ) {
    final uid = session?.userId ?? '';
    final uname = session?.username ?? '';
    var reports = 0, responds = 0;
    final grouped = <String, List<({bool isReport, String line})>>{};

    for (final inc in incidents) {
      final isReporter =
          uid.isNotEmpty &&
          (inc.reporterRef == uid || inc.reporterRef == uname);
      final isResponder =
          uid.isNotEmpty &&
          (inc.acceptedBy == uid ||
              inc.acceptedBy == uname ||
              inc.acceptedVolunteers.contains(uid) ||
              inc.acceptedVolunteers.contains(uname));
      if (!isReporter && !isResponder) continue;
      if (isReporter) reports++;
      if (isResponder) responds++;

      final dt = inc.createdAt.toLocal();
      final key =
          '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
      final tag = isReporter ? 'Laporan' : 'Respon';
      grouped.putIfAbsent(key, () => []).add((
        isReport: isReporter,
        line: '[$tag] ${inc.title} (${inc.status})',
      ));
    }

    final map = grouped.map(
      (key, items) => MapEntry(
        key,
        AccountDayActivity(
          hasReport: items.any((e) => e.isReport),
          hasRespond: items.any((e) => !e.isReport),
          entries: items.map((e) => e.line).toList(),
        ),
      ),
    );
    return SosAccountStats(
      reportCount: reports,
      respondCount: responds,
      activityByDate: map,
    );
  }
}
