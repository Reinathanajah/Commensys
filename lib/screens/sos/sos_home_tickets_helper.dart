import 'dart:async';

import '../../models/assignment_offer.dart';
import '../../models/incident.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../widgets/sos/home/home_ticket_entry.dart';
import '../sos/sos_screen_controller.dart';
import 'sos_controller_helpers.dart';
import 'sos_home_calendar_helper.dart';

Future<void> reloadHomeTickets(SosScreenController c) async {
  final session = c.authSession?.currentSession;
  if (session == null || session.authorizationHeader.isEmpty) {
    if (!c.isDisposed) {
      c.mutate(() {
        c.homeOffers = const <AssignmentOffer>[];
        c.homeFallbackIncidents = const <Incident>[];
        c.homeTicketsError = null;
        c.isHomeTicketsLoading = false;
      });
    }
    return;
  }
  c.mutate(() {
    c.isHomeTicketsLoading = true;
    c.homeTicketsError = null;
  });
  try {
    if (c.coherence != null) {
      await c.coherence!.refreshActiveIncidents(forceFull: true);
      if (!c.isDisposed && c.coherence!.lastHydrationError != null && c.coherence!.recentIncidents.isEmpty) {
        c.homeTicketsError = 'Gagal memuat tiket: ${c.coherence!.lastHydrationError}';
      }
    } else {
      final raw = await c.api.fetchIncidents(authorizationHeader: session.authorizationHeader);
      if (!c.isDisposed) c.homeFallbackIncidents = raw.map(Incident.fromMap).toList();
    }
    if (session.role == 'volunteer') {
      final pt = c.liveLocation?.currentPoint;
      final taskRows = await c.api.fetchVolunteerTasks(
        authorizationHeader: session.authorizationHeader,
        fromLat: pt?.latitude,
        fromLng: pt?.longitude,
      );
      if (!c.isDisposed) c.homeOffers = taskRows.map(AssignmentOffer.fromMap).toList();
    }
  } on ApiHttpException catch (err) {
    recordHandledError('SosTicketsReload', err);
    if (!c.isDisposed) c.homeTicketsError = 'Gagal memuat tiket: ${extractReadableApiError(err)}';
  } on Exception catch (err) {
    recordHandledError('SosTicketsReload', err);
    if (!c.isDisposed) c.homeTicketsError = 'Gagal memuat tiket: ${extractReadableApiError(err)}';
  } finally {
    if (!c.isDisposed) c.mutate(() => c.isHomeTicketsLoading = false);
  }
  await Future<void>.delayed(Duration.zero);
  if (!c.isDisposed) await reloadHomeCalendar(c);
}

Future<void> performHomeTicketDecision(
  SosScreenController c,
  HomeTicketEntry entry,
  String actionType,
) async {
  final auth = c.authSession?.currentSession?.authorizationHeader;
  if (auth == null || auth.isEmpty) return;
  final inc = entry.incident;
  try {
    final Map<String, dynamic> res = switch (actionType) {
      'accept' => await c.api.acceptAssignment(incidentId: inc.id, authorizationHeader: auth),
      'reject' => await c.api.rejectAssignment(incidentId: inc.id, authorizationHeader: auth),
      'cancel' => await c.api.cancelIncident(incidentId: inc.id, authorizationHeader: auth, note: 'Dibatalkan pelapor'),
      'resolve' => await c.api.resolveIncident(incidentId: inc.id, authorizationHeader: auth, note: 'Diselesaikan'),
      _ => <String, dynamic>{},
    };
    if (c.isDisposed) return;
    if (actionType == 'cancel' || res['purged'] == true || res['status'] == 'cancelled') {
      pruneIncidentFromSosState(c, inc.id);
      c.coherence?.notifyTerminalOutcome(incidentId: inc.id, eventTitle: inc.title, isCancelled: true);
    } else {
      final raw = res['incident'] is Map ? Map<String, dynamic>.from(res['incident'] as Map) : res;
      final updated = (raw['title'] != null && raw['id'] != null)
          ? Incident.fromMap(raw)
          : inc.copyWith(status: raw['status'] as String? ?? (actionType == 'resolve' ? 'resolved' : inc.status));
      c.coherence?.recordLocalIncident(updated);
      c.mutate(() {
        c.homeFallbackIncidents = c.homeFallbackIncidents.map((i) => i.id == inc.id ? updated : i).toList();
        if (actionType == 'resolve') c.homeOffers = c.homeOffers.where((o) => o.incidentId != inc.id).toList();
      });
      if (actionType == 'resolve') {
        c.coherence?.notifyTerminalOutcome(incidentId: updated.id, eventTitle: updated.title, isCancelled: false, incidentSnapshot: updated);
      } else {
        c.onFeedback?.call('Status tiket diperbarui.', isSuccess: true);
      }
    }
    unawaited(reloadHomeCalendar(c));
  } on ApiHttpException catch (err) {
    recordHandledError('SosTicketDecision', err);
    if (!c.isDisposed) { c.onFeedback?.call('Aksi tiket gagal: ${extractReadableApiError(err)}'); await reloadHomeTickets(c); }
  } on Exception catch (err) {
    recordHandledError('SosTicketDecision', err);
    if (!c.isDisposed) { c.onFeedback?.call('Aksi tiket gagal: ${extractReadableApiError(err)}'); await reloadHomeTickets(c); }
  }
}
