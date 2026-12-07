import '../../account_modal/sos_account_stats.dart';

export 'home_calendar_fallback.dart';

class HomeCalendarItem {
  final String id, activityType, activityLabel, title, briefExplanation, category, urgency, status, locationName, dateKey, timeWib;

  const HomeCalendarItem({
    required this.id, required this.activityType, required this.activityLabel, required this.title,
    required this.briefExplanation, this.category = 'other', this.urgency = 'P4',
    this.status = 'acknowledged', this.locationName = '', required this.dateKey, required this.timeWib,
  });

  bool get isRequest => activityType == 'request_ticket';

  factory HomeCalendarItem.fromMap(Map<String, dynamic> map) {
    final type = (map['activity_type'] as String? ?? 'request_ticket').trim();
    return HomeCalendarItem(
      id: (map['id'] ?? '').toString(),
      activityType: type,
      activityLabel: (map['activity_label'] as String? ?? (type == 'volunteer_ticket' ? 'Volunteer Ticket' : 'Request Ticket')).trim(),
      title: (map['title'] as String? ?? 'Tiket Komunitas').replaceFirst(RegExp(r'\s*·\s*Lokasi\s+\d+(?:\.\d+)?\s*$'), '').trim(),
      briefExplanation: (map['brief_explanation'] as String? ?? map['title'] as String? ?? 'Aktivitas koordinasi komunitas.').trim(),
      category: (map['category'] as String? ?? 'other').trim(),
      urgency: (map['urgency'] as String? ?? 'P4').trim(),
      status: (map['status'] as String? ?? 'acknowledged').trim(),
      locationName: (map['location_name'] as String? ?? '').trim(),
      dateKey: (map['date_key'] as String? ?? '').trim(),
      timeWib: (map['time_local'] ?? map['display_time'] ?? map['time_wib'] ?? '--:--').toString().replaceFirst(RegExp(r'\s*WIB$', caseSensitive: false), '').trim(),
    );
  }
}

class HomeCalendarDay {
  final bool hasRequest, hasVolunteer;
  final List<HomeCalendarItem> items;
  const HomeCalendarDay({this.hasRequest = false, this.hasVolunteer = false, this.items = const []});
}

class HomeCalendarData {
  final Map<String, HomeCalendarDay> daysByDate;
  final int totalRequests, totalVolunteers;
  final bool isLoading;
  final String? errorMessage;

  const HomeCalendarData({
    this.daysByDate = const {}, this.totalRequests = 0, this.totalVolunteers = 0,
    this.isLoading = false, this.errorMessage,
  });

  HomeCalendarData copyWith({
    Map<String, HomeCalendarDay>? daysByDate, int? totalRequests, int? totalVolunteers,
    bool? isLoading, String? errorMessage, bool clearError = false,
  }) => HomeCalendarData(
    daysByDate: daysByDate ?? this.daysByDate,
    totalRequests: totalRequests ?? this.totalRequests,
    totalVolunteers: totalVolunteers ?? this.totalVolunteers,
    isLoading: isLoading ?? this.isLoading,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

DateTime toWibWallTime(DateTime utcOrLocal) => utcOrLocal.toLocal();

String toDateKeyFromUtc(DateTime utcOrLocal) {
  final local = toWibWallTime(utcOrLocal);
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
}

String toWibClock(DateTime utcOrLocal) {
  final local = toWibWallTime(utcOrLocal);
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

String formatCalendarDisplayDate(String dateKey) {
  final parts = dateKey.split('-');
  if (parts.length != 3) return dateKey;
  final year = int.tryParse(parts[0]), month = int.tryParse(parts[1]), day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null || month < 1 || month > 12) return dateKey;
  return '$day ${indonesianMonths[month - 1]} $year';
}

DateTime calendarWindowMinMonth(DateTime wibNow) => DateTime(wibNow.year, wibNow.month - 11, 1);

bool isCalendarMonthAllowed(int year, int monthOneBased, DateTime wibNow) {
  final target = DateTime(year, monthOneBased, 1);
  return !target.isBefore(calendarWindowMinMonth(wibNow)) && !target.isAfter(DateTime(wibNow.year, wibNow.month, 1));
}

HomeCalendarData parseHomeCalendarData(Map<String, dynamic> raw) {
  final rawDates = raw['dates'] as Map? ?? const {};
  final parsed = <String, HomeCalendarDay>{};
  for (final entry in rawDates.entries) {
    final dayMap = Map<String, dynamic>.from(entry.value as Map? ?? const {});
    final items = (dayMap['items'] as List? ?? const [])
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => HomeCalendarItem.fromMap(Map<String, dynamic>.from(m)))
        .toList();
    parsed['${entry.key}'] = HomeCalendarDay(
      hasRequest: dayMap['has_request'] == true || items.any((i) => i.isRequest),
      hasVolunteer: dayMap['has_volunteer'] == true || items.any((i) => !i.isRequest),
      items: items,
    );
  }
  return HomeCalendarData(
    daysByDate: parsed,
    totalRequests: (raw['total_requests'] as num?)?.toInt() ?? 0,
    totalVolunteers: (raw['total_volunteers'] as num?)?.toInt() ?? 0,
  );
}
