import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../models/directory_member.dart';
import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/live_location_controller.dart';
import '../../services/reporter_coherence_controller.dart';

List<DirectoryMember> fallbackDirectoryFromPins(LiveLocationController? live) {
  final livePins = live?.activeUsers ?? const <UserPresencePin>[];
  return livePins
      .map(
        (p) => DirectoryMember(
          id: p.userId,
          username: p.username,
          displayName: p.displayName,
          role: p.role,
          isOnline: p.isOnline,
          isSelf: p.isSelf,
          latitude: p.point.latitude,
          longitude: p.point.longitude,
          accuracyM: p.accuracyM,
        ),
      )
      .toList();
}

void focusMemberOnMap(MapController controller, DirectoryMember member) {
  if (!member.hasCoordinates) return;
  try {
    controller.move(LatLng(member.latitude!, member.longitude!), 16.5);
  } on StateError catch (error) {
    ignoreExpectedCleanup('SosDirectoryMap', error);
  } on AssertionError catch (error) {
    ignoreExpectedCleanup('SosDirectoryMap', error);
  }
}

Future<List<DirectoryMember>> fetchSosDirectory({
  required ApiClient api,
  required AuthSessionService? authSession,
  required LiveLocationController? liveLocation,
}) async {
  final session = authSession?.currentSession;
  if (session == null) return fallbackDirectoryFromPins(liveLocation);
  final rows = await api.fetchUsersDirectory(
    authorizationHeader: session.authorizationHeader,
  );
  return rows.map(DirectoryMember.fromMap).toList();
}

Timer? startSosPipelinePolling({
  required Incident incident,
  required ReporterCoherenceController? coherence,
  required Incident? Function() getCurrent,
  required bool Function() isDisposed,
  required ValueChanged<Incident> onUpdate,
}) {
  if (incident.isPipelineConfirmedByBackend) return null;
  late Timer timer;
  timer = Timer.periodic(const Duration(seconds: 2), (_) async {
    final current = getCurrent();
    if (isDisposed() ||
        current == null ||
        current.isPipelineConfirmedByBackend) {
      timer.cancel();
      return;
    }
    final updated = await coherence?.syncIncidentPipeline(current.id);
    if (updated != null && !isDisposed()) {
      onUpdate(updated);
      if (updated.isPipelineConfirmedByBackend) timer.cancel();
    }
  });
  return timer;
}
