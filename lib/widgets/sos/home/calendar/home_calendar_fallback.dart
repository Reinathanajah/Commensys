import '../../../../models/assignment_offer.dart';
import '../../../../models/incident.dart';
import '../../../../services/auth_session_service.dart';
import '../../../map/resolved_location_helper.dart';
import '../ticket_pile/ticket_pile_stage_style.dart';
import 'home_calendar_models.dart';

bool _matchesIdentityRef(String? ref, String uid, String uname) =>
    (uid.isNotEmpty && ref == uid) || (uname.isNotEmpty && ref == uname);

bool _isVolunteerOnIncident(Incident inc, AssignmentOffer? off, String uid, String uname) {
  if (_matchesIdentityRef(inc.acceptedBy, uid, uname)) return true;
  if (uid.isNotEmpty && inc.acceptedVolunteers.contains(uid)) return true;
  if (uname.isNotEmpty && inc.acceptedVolunteers.contains(uname)) return true;
  return off != null && (off.isAccepted || off.isCompleted);
}

void _appendCalendarBucketItem(
  Map<String, List<HomeCalendarItem>> buckets, {
  required Incident inc,
  required String activityType,
  required String activityLabel,
  required String title,
  required String brief,
  required String location,
  required DateTime at,
}) {
  final key = toDateKeyFromUtc(at);
  buckets.putIfAbsent(key, () => []).add(HomeCalendarItem(
    id: inc.id,
    activityType: activityType,
    activityLabel: activityLabel,
    title: title,
    briefExplanation: brief,
    category: inc.category,
    urgency: inc.urgency,
    status: inc.status,
    locationName: location,
    dateKey: key,
    timeWib: toWibClock(at),
  ));
}

HomeCalendarData buildFallbackCalendarData(
  AuthSession? session,
  List<Incident> incidents,
  List<AssignmentOffer> offers, {
  DateTime? now,
  bool isLoading = false,
  String? errorMessage,
}) {
  final uid = (session?.userId ?? '').trim();
  final uname = (session?.username ?? '').trim();
  final cutoff = (now ?? DateTime.now().toUtc()).subtract(const Duration(days: 366));
  final byId = <String, Incident>{for (final o in offers) o.incident.id: o.incident, for (final i in incidents) i.id: i};
  final offerById = <String, AssignmentOffer>{for (final o in offers) o.incidentId: o};
  final buckets = <String, List<HomeCalendarItem>>{};
  var reqCount = 0;
  var volCount = 0;

  for (final inc in byId.values) {
    if (inc.createdAt.toUtc().isBefore(cutoff)) continue;
    final isRep = _matchesIdentityRef(inc.reporterRef, uid, uname);
    final off = offerById[inc.id];
    final isVol = _isVolunteerOnIncident(inc, off, uid, uname);
    if (!isRep && !isVol) continue;
    final brief = inc.description.trim().isNotEmpty ? inc.description.trim() : inc.title.trim();
    final cleanTitle = formatCuratedSummary(inc.title);
    final cleanLoc = normalizeDisplayLocationName(inc.locationName, inc.latitude, inc.longitude);
    if (isRep) {
      reqCount++;
      _appendCalendarBucketItem(
        buckets,
        inc: inc,
        activityType: 'request_ticket',
        activityLabel: 'Request Ticket',
        title: cleanTitle,
        brief: brief,
        location: cleanLoc,
        at: inc.createdAt,
      );
    }
    if (isVol) {
      volCount++;
      _appendCalendarBucketItem(
        buckets,
        inc: inc,
        activityType: 'volunteer_ticket',
        activityLabel: 'Volunteer Ticket',
        title: cleanTitle,
        brief: brief,
        location: cleanLoc,
        at: off?.respondedAt ?? inc.createdAt,
      );
    }
  }
  return HomeCalendarData(
    daysByDate: buckets.map((k, items) => MapEntry(k, HomeCalendarDay(
      hasRequest: items.any((i) => i.isRequest),
      hasVolunteer: items.any((i) => !i.isRequest),
      items: items,
    ))),
    totalRequests: reqCount,
    totalVolunteers: volCount,
    isLoading: isLoading,
    errorMessage: errorMessage,
  );
}

/// Merge server 1-year history with live local/coherence tickets without duplicating (activityType, id).
HomeCalendarData mergeHomeCalendarData(HomeCalendarData server, HomeCalendarData local) {
  final indexed = <String, HomeCalendarItem>{};
  for (final day in server.daysByDate.values) {
    for (final item in day.items) {
      indexed['${item.activityType}:${item.id}'] = item;
    }
  }
  for (final day in local.daysByDate.values) {
    for (final item in day.items) {
      final k = '${item.activityType}:${item.id}';
      final prev = indexed[k];
      indexed[k] = prev == null
          ? item
          : HomeCalendarItem(
              id: prev.id, activityType: prev.activityType, activityLabel: prev.activityLabel,
              title: item.title.isNotEmpty ? item.title : prev.title,
              briefExplanation: item.briefExplanation.isNotEmpty ? item.briefExplanation : prev.briefExplanation,
              category: item.category, urgency: item.urgency, status: item.status,
              locationName: item.locationName.isNotEmpty ? item.locationName : prev.locationName,
              dateKey: prev.dateKey.isNotEmpty ? prev.dateKey : item.dateKey,
              timeWib: prev.timeWib.isNotEmpty ? prev.timeWib : item.timeWib,
            );
    }
  }
  final buckets = <String, List<HomeCalendarItem>>{};
  var reqCount = 0, volCount = 0;
  for (final item in indexed.values) {
    if (item.isRequest) { reqCount++; } else { volCount++; }
    if (item.dateKey.isEmpty) continue;
    buckets.putIfAbsent(item.dateKey, () => []).add(item);
  }
  return HomeCalendarData(
    daysByDate: buckets.map((k, items) {
      items.sort((a, b) => b.timeWib.compareTo(a.timeWib));
      return MapEntry(k, HomeCalendarDay(
        hasRequest: items.any((i) => i.isRequest), hasVolunteer: items.any((i) => !i.isRequest), items: items,
      ));
    }),
    totalRequests: reqCount,
    totalVolunteers: volCount,
    isLoading: server.isLoading,
    errorMessage: server.errorMessage,
  );
}
