import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/api/api_http_exception.dart';
import '../../services/app_error_logger.dart';

import '../../services/coherence/event_notification_dispatcher.dart';
import '../../services/coherence/pipeline_event_merger.dart';
import '../../services/reporter_coherence_controller.dart';
import '../../services/websocket_service.dart';
import '../../widgets/sos/home/calendar/home_calendar_models.dart';
import 'sos_directory_actions.dart';
import 'sos_home_calendar_helper.dart';
import 'sos_screen_controller.dart';

const String _kPrefNotificationsOn = 'commensys.notifications_enabled';
const String _kLegacyPrefSoundOn = 'commensys.sound_on';

Future<({bool notificationEnabled})> readSosDevicePrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final notif = prefs.getBool(_kPrefNotificationsOn) ?? prefs.getBool(_kLegacyPrefSoundOn) ?? true;
    AppNotificationPreferences.enabled.value = notif;
    return (notificationEnabled: notif);
  } on MissingPluginException {
    return (notificationEnabled: true);
  } on Exception catch (e) {
    recordHandledError('SosPrefs.read', e);
    return (notificationEnabled: true);
  }
}

Future<void> hydrateSosDevicePrefs(SosScreenController c) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (c.isDisposed) return;
    final n = prefs.getBool(_kPrefNotificationsOn) ?? prefs.getBool(_kLegacyPrefSoundOn);
    if (n != null) { c.isNotificationOn = n; AppNotificationPreferences.enabled.value = n; }
    c.mutate(() {});
  } on MissingPluginException {
    // Headless unit test runner without native preferences plugin.
  } on Exception catch (e) {
    recordHandledError('SosPrefs.hydrate', e);
  }
}

Future<void> saveSosDevicePref(String key, bool value) async {
  if (key == _kPrefNotificationsOn || key == _kLegacyPrefSoundOn) {
    AppNotificationPreferences.enabled.value = value;
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  } on MissingPluginException {
    // Headless unit test runner without native preferences plugin.
  } on Exception catch (e) {
    recordHandledError('SosPrefs.save($key)', e);
  }
}

String get sosPrefNotificationKey => _kPrefNotificationsOn;

bool isSosPurgeEvent(Map<String, dynamic> event) =>
    event['type'] == 'incident.purged' ||
    event['purged'] == true ||
    event['purged_by_admin'] == true ||
    event['purged_by_reporter'] == true;

void pruneIncidentFromSosState(SosScreenController c, String id) {
  c.coherence?.purgeIncident(id);
  c.mutate(() {
    c.homeFallbackIncidents = c.homeFallbackIncidents.where((i) => i.id != id).toList();
    c.homeOffers = c.homeOffers.where((o) => o.incidentId != id).toList();
    if (c.activeIncident?.id == id) c.activeIncident = null;
    if (c.serverHomeCalendar.daysByDate.isNotEmpty) {
      final prunedDays = <String, HomeCalendarDay>{};
      for (final entry in c.serverHomeCalendar.daysByDate.entries) {
        final kept = entry.value.items.where((item) => item.id != id).toList();
        if (kept.isNotEmpty) {
          prunedDays[entry.key] = HomeCalendarDay(hasRequest: kept.any((i) => i.isRequest), hasVolunteer: kept.any((i) => !i.isRequest), items: kept);
        }
      }
      c.serverHomeCalendar = c.serverHomeCalendar.copyWith(daysByDate: prunedDays);
    }
    syncHomeCalendarWithLocal(c);
  });
}

StreamSubscription<Map<String, dynamic>>? attachSosSocketListener(
  SosScreenController controller,
  CoordinationSocket? socket,
  ReporterCoherenceController? coherence,
) {
  try {
    return socket?.messages.listen((rawEvent) {
      if (controller.isDisposed) return;
      final event = normalizeIncidentWsFrame(rawEvent);
      final id = (event['id'] ?? '').toString().trim();
      if (id.isEmpty) return;
      if (isSosPurgeEvent(event) || event['status'] == 'cancelled') {
        pruneIncidentFromSosState(controller, id);
        unawaited(reloadHomeCalendar(controller));
        return;
      }
      if (coherence == null && controller.homeFallbackIncidents.any((e) => e.id == id)) {
        controller.mutate(() {
          controller.homeFallbackIncidents = [
            for (final item in controller.homeFallbackIncidents)
              item.id == id ? mergePipelineEvent(item, event) : item,
          ];
        });
      }
      if (controller.activeIncident == null || id != controller.activeIncident!.id) return;
      final updated = coherence != null ? coherence.applyPipelineEvent(event) : mergePipelineEvent(controller.activeIncident!, event);
      if (updated != null) {
        controller.trackIncident(updated);
      } else if (event['type'] == 'incident.purged') {
        pruneIncidentFromSosState(controller, id);
      }
    });
  } on StateError catch (e) { recordHandledError('SosSocket', e); return null; }
  on Exception catch (e) { recordHandledError('SosSocket', e); return null; }
}

Future<void> reloadSosDirectory(SosScreenController c) async {
  c.mutate(() { c.isDirectoryLoading = true; c.directoryError = null; });
  try {
    final list = await fetchSosDirectory(api: c.api, authSession: c.authSession, liveLocation: c.liveLocation);
    if (!c.isDisposed) c.mutate(() => c.directoryMembers = list);
  } on ApiHttpException catch (e) { _setDirError(c, e); } on Exception catch (e) { _setDirError(c, e); }
  finally { if (!c.isDisposed) c.mutate(() => c.isDirectoryLoading = false); }
}

void _setDirError(SosScreenController c, Object err) {
  recordHandledError('SosDirectory', err);
  if (!c.isDisposed) c.mutate(() => c.directoryError = extractReadableApiError(err, fallback: '$err'));
}
