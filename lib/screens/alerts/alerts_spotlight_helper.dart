import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/coherence/in_app_event_banner_helper.dart';
import '../../services/offline/offline_submission_queue.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../services/reporter_coherence_controller.dart';
import 'alerts_data_helper.dart';
import 'alerts_realtime_helper.dart';

void toggleAlertsListeners(
  ReporterCoherenceController? coh, OfflineSubmissionQueue? queue, UserRelationsController? rel,
  VoidCallback listener, bool attach,
) {
  for (final l in <Listenable?>[coh, queue, rel]) { attach ? l?.addListener(listener) : l?.removeListener(listener); }
}

List<Incident> filterAlertsWithRelations({
  required List<Incident> serverIncidents, required ReporterCoherenceController? coherence,
  required UserRelationsController? relations, required String filter, String? currentUserId,
}) => mergeAndFilterIncidents(
  serverIncidents: serverIncidents, coherence: coherence, filter: filter, currentUserId: currentUserId,
).where((i) => !(relations?.isAuthorHidden(i.reporterRef) ?? false)).toList();

void upsertAlertListSnapshot(List<Incident> list, Incident snap) {
  final idx = list.indexWhere((i) => i.id == snap.id);
  idx >= 0 ? list[idx] = snap : list.insert(0, snap);
}

Future<void> executeAlertScreenAction({
  required BuildContext context, required bool Function() isMounted, required AuthSessionService? authSession,
  required Future<Map<String, dynamic>> Function(String auth) call, required List<Incident> serverIncidents,
  required ReporterCoherenceController? coherence, required void Function(VoidCallback fn) setStateFn,
  required Future<void> Function() refreshFn, required VoidCallback onResolveSelected, Incident? target, String? action,
}) async {
  final auth = authSession?.currentSession?.authorizationHeader;
  if (auth == null || auth.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final res = await call(auth);
    if (!isMounted()) return;
    if (target != null && action != null) {
      setStateFn(() {
        applyDecisionResultToAlertList(serverIncidents: serverIncidents, target: target, action: action, response: res, coherence: coherence);
        if (action == 'resolve') onResolveSelected();
      });
      if (action == 'cancel' || action == 'resolve') {
        final snap = serverIncidents.where((i) => i.id == target.id).firstOrNull;
        coherence?.notifyTerminalOutcome(incidentId: target.id, eventTitle: target.title, isCancelled: action == 'cancel', incidentSnapshot: snap);
      }
    } else { await refreshFn(); }
  } on ApiHttpException catch (err) {
    recordHandledError('AlertsAction', err);
    if (isMounted()) messenger?.showSnackBar(SnackBar(content: Text('Aksi gagal: ${extractReadableApiError(err)}')));
  } on Exception catch (err) {
    recordHandledError('AlertsAction', err);
    if (isMounted()) messenger?.showSnackBar(SnackBar(content: Text('Aksi gagal: ${extractReadableApiError(err)}')));
  }
}

/// Orchestrates the 3-step Lihat transition: settle Alerts page -> tap Selesai box -> open resolved ticket.
Future<void> runAlertsResolvedSpotlight({
  required ResolvedTicketSpotlightRequest request, required int requestSeq, required int Function() currentSeq,
  required bool Function() isMounted, required bool Function() reducedMotion, required GlobalKey resolvedPillKey,
  required List<Incident> serverIncidents, required ReporterCoherenceController? coherence,
  required void Function(bool pressing) setPressingResolved, required void Function(Incident resolved) commitResolvedSnapshot,
  required void Function(String filter) selectFilter, required List<Incident> Function() resolveFilteredItems,
  required Future<void> Function(Incident target, List<Incident> all) openTicketDialog,
}) async {
  bool alive() => isMounted() && requestSeq == currentSeq();
  final fast = reducedMotion();
  if (request.incidentSnapshot != null) { commitResolvedSnapshot(request.incidentSnapshot!); coherence?.recordLocalIncident(request.incidentSnapshot!); }
  await Future<void>.delayed(fast ? const Duration(milliseconds: 1) : Duration(milliseconds: request.alreadyOnAlertsPage ? 120 : 270));
  if (!alive()) return;
  final pillCtx = resolvedPillKey.currentContext;
  if (pillCtx != null && pillCtx.mounted) {
    await Scrollable.ensureVisible(pillCtx, duration: fast ? Duration.zero : const Duration(milliseconds: 180), curve: Curves.easeOutCubic, alignment: 0.5);
    if (!alive()) return;
  }
  setPressingResolved(true);
  await Future<void>.delayed(fast ? const Duration(milliseconds: 1) : const Duration(milliseconds: 120));
  if (!alive()) return;
  setPressingResolved(false);
  selectFilter('resolved');
  await Future<void>.delayed(fast ? const Duration(milliseconds: 1) : const Duration(milliseconds: 240));
  if (!alive()) return;
  final items = resolveFilteredItems();
  final match = items.where((i) => i.id == request.incidentId).firstOrNull ?? request.incidentSnapshot ?? serverIncidents.where((i) => i.id == request.incidentId).firstOrNull;
  if (match != null) await openTicketDialog(match, items);
}
