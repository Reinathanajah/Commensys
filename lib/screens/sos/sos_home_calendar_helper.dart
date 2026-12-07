import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/audio/incident_audio_player_service.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../widgets/sos/home/calendar/home_calendar_models.dart';
import '../../widgets/sos/home/home_ticket_detail_dialog.dart';
import '../../widgets/sos/home/home_ticket_entry.dart';
import '../../widgets/sos/home/stats/home_stat_models.dart';
import '../sos/sos_home_tickets_helper.dart';
import '../sos/sos_screen_controller.dart';

void syncHomeCalendarWithLocal(SosScreenController c) {
  final session = c.authSession?.currentSession;
  if (session == null || session.authorizationHeader.isEmpty) {
    c.homeCalendar = const HomeCalendarData();
    return;
  }
  final live = buildFallbackCalendarData(session, c.coherence?.recentIncidents ?? c.homeFallbackIncidents, c.homeOffers);
  c.homeCalendar = mergeHomeCalendarData(c.serverHomeCalendar, live);
}

void onSosCoherenceCalendarSync(SosScreenController c) {
  c.mutate(() {
    if (c.homeTicketEntries.isNotEmpty || (c.coherence?.recentIncidents.isNotEmpty ?? false)) {
      c.homeTicketsError = null;
    }
    syncHomeCalendarWithLocal(c);
  });
  final session = c.authSession?.currentSession;
  if (session == null || session.authorizationHeader.isEmpty || c.isCalendarSyncInFlight) return;
  final uid = session.userId.trim(), uname = session.username.trim();
  final serverIds = <String>{for (final d in c.serverHomeCalendar.daysByDate.values) for (final item in d.items) item.id};
  final needsSync = (c.coherence?.recentIncidents ?? const <Incident>[]).any((inc) {
    if (inc.status == 'queued_offline') return false;
    final mine = (uid.isNotEmpty && (inc.reporterRef == uid || inc.acceptedBy == uid || inc.acceptedVolunteers.contains(uid))) ||
        (uname.isNotEmpty && (inc.reporterRef == uname || inc.acceptedBy == uname || inc.acceptedVolunteers.contains(uname)));
    return mine && !serverIds.contains(inc.id);
  });
  if (needsSync) c.refreshHomeCalendar();
}

VoidCallback attachSosSessionCalendarSync(SosScreenController c) {
  var lastUid = c.authSession?.currentSession?.userId;
  void onSessionChanged() {
    final nextUid = c.authSession?.currentSession?.userId;
    if (c.isDisposed || nextUid == lastUid) return;
    lastUid = nextUid;
    c.serverHomeCalendar = const HomeCalendarData();
    reloadHomeTickets(c);
  }
  c.authSession?.sessionListenable.addListener(onSessionChanged);
  return () => c.authSession?.sessionListenable.removeListener(onSessionChanged);
}

void _onCalErr(SosScreenController c, Object err) {
  recordHandledError('SosCalendar', err);
  if (c.isDisposed) return;
  c.mutate(() {
    syncHomeCalendarWithLocal(c);
    final msg = c.homeCalendar.daysByDate.isEmpty ? extractReadableApiError(err, fallback: 'Gagal memuat riwayat kalender.') : null;
    c.homeCalendar = c.homeCalendar.copyWith(isLoading: false, errorMessage: msg, clearError: msg == null);
  });
}

Future<void> reloadHomeCalendar(SosScreenController c) async {
  final session = c.authSession?.currentSession;
  if (session == null || session.authorizationHeader.isEmpty) {
    if (!c.isDisposed) c.mutate(() { c.serverHomeCalendar = const HomeCalendarData(); c.homeCalendar = const HomeCalendarData(); });
    return;
  }
  if (c.isCalendarSyncInFlight) return;
  c.isCalendarSyncInFlight = true;
  c.mutate(() => c.homeCalendar = c.homeCalendar.copyWith(isLoading: true, clearError: true));
  try {
    final raw = await c.api.fetchCalendarHistory(authorizationHeader: session.authorizationHeader);
    if (c.isDisposed) return;
    c.mutate(() { c.serverHomeCalendar = raw.containsKey('dates') ? parseHomeCalendarData(raw) : const HomeCalendarData(); syncHomeCalendarWithLocal(c); });
  } on ApiHttpException catch (err) { _onCalErr(c, err); } on Exception catch (err) { _onCalErr(c, err); }
  finally { c.isCalendarSyncInFlight = false; }
  if (!c.isDisposed) await reloadHomeStats(c);
}

void _onStatErr(SosScreenController c, AuthSession? session, Object err) {
  recordHandledError('SosStats', err);
  if (c.isDisposed) return;
  final fallback = buildFallbackHomeStats(session, c.homeCalendar, allIncidents: c.coherence?.recentIncidents ?? c.homeFallbackIncidents);
  final empty = fallback.totalActivities == 0 && fallback.currentMonthIncidents == 0;
  c.mutate(() => c.homeStats = empty ? fallback.copyWith(isLoading: false, errorMessage: extractReadableApiError(err, fallback: 'Gagal memuat statistik.')) : fallback.copyWith(isLoading: false));
}

Future<void> reloadHomeStats(SosScreenController c) async {
  final session = c.authSession?.currentSession;
  if (session == null || session.authorizationHeader.isEmpty) {
    if (!c.isDisposed) c.mutate(() => c.homeStats = const HomeStatsData());
    return;
  }
  c.mutate(() => c.homeStats = c.homeStats.copyWith(isLoading: true, clearError: true));
  try {
    final raw = await c.api.fetchUserStats(authorizationHeader: session.authorizationHeader);
    if (c.isDisposed) return;
    c.mutate(() => c.homeStats = raw.containsKey('months') ? parseHomeStatsData(raw) : buildFallbackHomeStats(session, c.homeCalendar, allIncidents: c.coherence?.recentIncidents ?? c.homeFallbackIncidents));
  } on ApiHttpException catch (err) { _onStatErr(c, session, err); } on Exception catch (err) { _onStatErr(c, session, err); }
}

Future<void> openCalendarTicketDetail(BuildContext context, SosScreenController c, HomeCalendarItem item, {IncidentAudioPlayerService? audioPlayer, UserRelationsController? relations, VoidCallback? onOpenMap}) async {
  final session = c.authSession?.currentSession;
  HomeTicketEntry? entry = c.homeTicketEntries.where((e) => e.incident.id == item.id).firstOrNull;
  if (entry == null && session != null && session.authorizationHeader.isNotEmpty) {
    try {
      final raw = await c.api.fetchIncident(ticketId: item.id, authorizationHeader: session.authorizationHeader);
      if (raw['id'] != null) entry = HomeTicketEntry(incident: Incident.fromMap(raw));
    } on ApiHttpException catch (err) { recordHandledError('SosCalDetail', err); } on Exception catch (err) { recordHandledError('SosCalDetail', err); }
  }
  if (entry == null) {
    if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Gagal memuat detail tiket.')));
    return;
  }
  if (!context.mounted) return;
  await showHomeTicketDetailDialog(
    context, entry: entry, userRole: session?.role ?? 'reporter', currentUserId: session?.userId,
    api: c.api, authSession: c.authSession, relations: relations, allIncidents: c.coherence?.recentIncidents ?? c.homeFallbackIncidents,
    audioPlayer: c.audioPlayer ?? audioPlayer, authorizationHeader: session?.authorizationHeader,
    onOpenMap: onOpenMap, onDecision: (act) => c.decideHomeTicket(entry!, act),
  );
}
