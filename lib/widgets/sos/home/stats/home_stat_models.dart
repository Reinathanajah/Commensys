import '../../../../models/incident.dart';
import '../../../../services/auth_session_service.dart';
import '../calendar/home_calendar_models.dart';

class HomeDayIncidentStat {
  final int day, count;
  final String dateKey, label;
  const HomeDayIncidentStat({required this.day, required this.dateKey, required this.label, this.count = 0});

  factory HomeDayIncidentStat.fromMap(Map<String, dynamic> map) => HomeDayIncidentStat(
    day: (map['day'] as num?)?.toInt() ?? 0,
    dateKey: (map['date_key'] ?? '').toString(),
    label: (map['label'] ?? '').toString(),
    count: (map['count'] as num?)?.toInt() ?? 0,
  );
}

class HomeMonthStat {
  final String monthKey, label, fullLabel;
  final int requests, volunteers, resolved, total;
  const HomeMonthStat({required this.monthKey, required this.label, required this.fullLabel, this.requests = 0, this.volunteers = 0, this.resolved = 0, this.total = 0});

  factory HomeMonthStat.fromMap(Map<String, dynamic> map) => HomeMonthStat(
    monthKey: (map['month_key'] ?? '').toString(), label: (map['label'] ?? '').toString(),
    fullLabel: (map['full_label'] ?? map['label'] ?? '').toString(),
    requests: (map['requests'] as num?)?.toInt() ?? 0, volunteers: (map['volunteers'] as num?)?.toInt() ?? 0,
    resolved: (map['resolved'] as num?)?.toInt() ?? 0, total: (map['total'] as num?)?.toInt() ?? 0,
  );
}

class HomeUserAttributeSummary {
  final String id, username, displayName, role, profession, phone;
  final bool verified;
  const HomeUserAttributeSummary({this.id = '', this.username = '', this.displayName = 'Warga Siaga', this.role = 'reporter', this.profession = '', this.phone = '', this.verified = false});

  factory HomeUserAttributeSummary.fromMap(Map<String, dynamic> map) => HomeUserAttributeSummary(
    id: (map['id'] ?? '').toString(), username: (map['username'] ?? '').toString(),
    displayName: (map['display_name'] ?? map['username'] ?? 'Warga Siaga').toString(),
    role: (map['role'] ?? 'reporter').toString(), profession: (map['profession'] ?? '').toString().trim(),
    phone: (map['phone'] ?? '').toString().trim(), verified: map['verified'] == true,
  );
}

class HomeStatsData {
  final HomeUserAttributeSummary user;
  final int totalActivities, overallCompletionPct, currentMonthIncidents, currentMonthPeakDay;
  final String currentMonthLabel;
  final int totalRequests, resolvedRequests, requestDeltaMonth, requestCompletionPct;
  final int totalVolunteers, resolvedVolunteers, volunteerDeltaMonth, volunteerCompletionPct, peakMonthTotal;
  final List<HomeDayIncidentStat> currentMonthDays;
  final List<HomeMonthStat> months;
  final bool isLoading;
  final String? errorMessage;

  const HomeStatsData({
    this.user = const HomeUserAttributeSummary(), this.totalActivities = 0, this.overallCompletionPct = 0,
    this.currentMonthIncidents = 0, this.currentMonthPeakDay = 0, this.currentMonthLabel = '',
    this.totalRequests = 0, this.resolvedRequests = 0, this.requestDeltaMonth = 0, this.requestCompletionPct = 0,
    this.totalVolunteers = 0, this.resolvedVolunteers = 0, this.volunteerDeltaMonth = 0, this.volunteerCompletionPct = 0,
    this.peakMonthTotal = 0, this.currentMonthDays = const [], this.months = const [], this.isLoading = false, this.errorMessage,
  });

  HomeStatsData copyWith({bool? isLoading, String? errorMessage, bool clearError = false}) => HomeStatsData(
    user: user, totalActivities: totalActivities, overallCompletionPct: overallCompletionPct,
    currentMonthIncidents: currentMonthIncidents, currentMonthPeakDay: currentMonthPeakDay, currentMonthLabel: currentMonthLabel,
    totalRequests: totalRequests, resolvedRequests: resolvedRequests, requestDeltaMonth: requestDeltaMonth, requestCompletionPct: requestCompletionPct,
    totalVolunteers: totalVolunteers, resolvedVolunteers: resolvedVolunteers, volunteerDeltaMonth: volunteerDeltaMonth, volunteerCompletionPct: volunteerCompletionPct,
    peakMonthTotal: peakMonthTotal, currentMonthDays: currentMonthDays, months: months,
    isLoading: isLoading ?? this.isLoading, errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

const _shortIdMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
int _pct(int n, int d) => d > 0 ? ((n / d) * 100).round() : 0;
int _statInt(Map<String, dynamic> raw, String key, [int fallback = 0]) =>
    (raw[key] as num?)?.toInt() ?? fallback;

List<T> _parseStatList<T>(dynamic raw, T Function(Map<String, dynamic>) builder) =>
    (raw as List? ?? const []).whereType<Map<dynamic, dynamic>>().map((m) => builder(Map<String, dynamic>.from(m))).toList();

HomeStatsData parseHomeStatsData(Map<String, dynamic> raw) {
  final monthsList = _parseStatList(raw['months'], HomeMonthStat.fromMap);
  final daysList = _parseStatList(raw['current_month_days'], HomeDayIncidentStat.fromMap);
  final fallbackMonthCount = monthsList.isNotEmpty ? monthsList.last.total : _statInt(raw, 'total_activities');
  final fallbackPeakDay = daysList.fold<int>(0, (mx, d) => d.count > mx ? d.count : mx);
  return HomeStatsData(
    user: HomeUserAttributeSummary.fromMap(Map<String, dynamic>.from(raw['user_summary'] as Map? ?? const {})),
    totalActivities: _statInt(raw, 'total_activities'),
    overallCompletionPct: _statInt(raw, 'overall_completion_pct'),
    currentMonthIncidents: _statInt(raw, 'current_month_incidents', fallbackMonthCount),
    currentMonthPeakDay: _statInt(raw, 'current_month_peak_day', fallbackPeakDay),
    currentMonthLabel: (raw['current_month_label'] ?? '').toString(),
    totalRequests: _statInt(raw, 'total_requests'),
    resolvedRequests: _statInt(raw, 'resolved_requests'),
    requestDeltaMonth: _statInt(raw, 'request_delta_month'),
    requestCompletionPct: _statInt(raw, 'request_completion_pct'),
    totalVolunteers: _statInt(raw, 'total_volunteers'),
    resolvedVolunteers: _statInt(raw, 'resolved_volunteers'),
    volunteerDeltaMonth: _statInt(raw, 'volunteer_delta_month'),
    volunteerCompletionPct: _statInt(raw, 'volunteer_completion_pct'),
    peakMonthTotal: _statInt(raw, 'peak_month_total'),
    currentMonthDays: daysList,
    months: monthsList,
  );
}

typedef _MonthCountBucket = ({int req, int vol, int res});

({Map<String, _MonthCountBucket> byMonth, int reqRes, int volRes}) _aggregateCalendarMonths(
  HomeCalendarData calendar,
) {
  var reqRes = 0;
  var volRes = 0;
  final byMonth = <String, _MonthCountBucket>{};
  for (final day in calendar.daysByDate.values) {
    for (final item in day.items) {
      final mk = item.dateKey.length >= 7 ? item.dateKey.substring(0, 7) : '';
      if (mk.isEmpty) continue;
      final isRes = item.status == 'resolved';
      final prev = byMonth[mk] ?? (req: 0, vol: 0, res: 0);
      byMonth[mk] = (
        req: prev.req + (item.isRequest ? 1 : 0),
        vol: prev.vol + (item.isRequest ? 0 : 1),
        res: prev.res + (isRes ? 1 : 0),
      );
      if (isRes && item.isRequest) {
        reqRes++;
      } else if (isRes) {
        volRes++;
      }
    }
  }
  return (byMonth: byMonth, reqRes: reqRes, volRes: volRes);
}

List<HomeMonthStat> _buildRolling12Months(DateTime wibNow, Map<String, _MonthCountBucket> byMonth) {
  final months = <HomeMonthStat>[];
  for (var off = 11; off >= 0; off--) {
    final totalM = (wibNow.year * 12 + (wibNow.month - 1)) - off;
    final yr = totalM ~/ 12;
    final m0 = totalM % 12;
    final mk = '${yr.toString().padLeft(4, '0')}-${(m0 + 1).toString().padLeft(2, '0')}';
    final b = byMonth[mk] ?? (req: 0, vol: 0, res: 0);
    months.add(HomeMonthStat(
      monthKey: mk,
      label: _shortIdMonths[m0],
      fullLabel: '${_shortIdMonths[m0]} $yr',
      requests: b.req,
      volunteers: b.vol,
      resolved: b.res,
      total: b.req + b.vol,
    ));
  }
  return months;
}

List<int> _computeCurrentMonthDayCounts(
  DateTime wibNow,
  String curMKey,
  int daysInM,
  HomeCalendarData calendar,
  List<Incident> allIncidents,
) {
  final dayCounts = List<int>.filled(daysInM, 0);
  if (allIncidents.isNotEmpty) {
    for (final inc in allIncidents) {
      final w = toWibWallTime(inc.createdAt);
      if (w.year == wibNow.year && w.month == wibNow.month) dayCounts[w.day - 1]++;
    }
    return dayCounts;
  }
  calendar.daysByDate.forEach((dk, day) {
    if (dk.startsWith(curMKey) && dk.length >= 10) {
      final d = int.tryParse(dk.substring(8, 10));
      if (d != null && d >= 1 && d <= daysInM) dayCounts[d - 1] += day.items.length;
    }
  });
  return dayCounts;
}

HomeUserAttributeSummary _buildFallbackUserSummary(AuthSession? session) => HomeUserAttributeSummary(
  id: session?.userId ?? '',
  username: session?.username ?? '',
  displayName: session?.displayName ?? 'Warga Siaga',
  role: session?.role ?? 'reporter',
  profession: session?.profession ?? '',
  phone: session?.phone ?? '',
  verified: session?.verified ?? false,
);

HomeStatsData buildFallbackHomeStats(
  AuthSession? session,
  HomeCalendarData calendar, {
  List<Incident> allIncidents = const [],
  DateTime? now,
}) {
  final wibNow = toWibWallTime(now ?? DateTime.now());
  final agg = _aggregateCalendarMonths(calendar);
  final months = _buildRolling12Months(wibNow, agg.byMonth);
  final curMKey = '${wibNow.year.toString().padLeft(4, '0')}-${wibNow.month.toString().padLeft(2, '0')}';
  final daysInM = DateTime(wibNow.year, wibNow.month + 1, 0).day;
  final dayCounts = _computeCurrentMonthDayCounts(wibNow, curMKey, daysInM, calendar, allIncidents);
  final monthDays = [
    for (var d = 1; d <= daysInM; d++)
      HomeDayIncidentStat(
        day: d,
        dateKey: '$curMKey-${d.toString().padLeft(2, '0')}',
        label: '$d ${_shortIdMonths[wibNow.month - 1]} ${wibNow.year}',
        count: dayCounts[d - 1],
      ),
  ];
  final cur = months.last;
  final prev = months[months.length - 2];
  final req = calendar.totalRequests;
  final vol = calendar.totalVolunteers;
  final total = req + vol;
  return HomeStatsData(
    user: _buildFallbackUserSummary(session),
    totalActivities: total,
    overallCompletionPct: _pct(agg.reqRes + agg.volRes, total),
    currentMonthIncidents: dayCounts.fold<int>(0, (s, c) => s + c),
    currentMonthPeakDay: dayCounts.fold<int>(0, (mx, c) => c > mx ? c : mx),
    totalRequests: req,
    resolvedRequests: agg.reqRes,
    requestDeltaMonth: cur.requests - prev.requests,
    requestCompletionPct: _pct(agg.reqRes, req),
    totalVolunteers: vol,
    resolvedVolunteers: agg.volRes,
    volunteerDeltaMonth: cur.volunteers - prev.volunteers,
    volunteerCompletionPct: _pct(agg.volRes, vol),
    peakMonthTotal: months.fold<int>(0, (mx, m) => m.total > mx ? m.total : mx),
    currentMonthDays: monthDays,
    months: months,
  );
}
