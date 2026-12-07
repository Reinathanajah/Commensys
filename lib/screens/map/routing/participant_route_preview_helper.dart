import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../models/incident.dart';
import '../../../services/api/api_http_exception.dart';
import '../../../services/api_client.dart';
import '../../../services/app_error_logger.dart';
import '../../../services/calls/call_models.dart';
import '../../../services/live_location_controller.dart';
import '../../../services/osrm/route_models.dart';
import '../../../services/osrm/route_prefetch_cache.dart';
import '../../../widgets/map/osm_avatar_pin.dart';
import '../map_route_estimator.dart';

typedef ParticipantMapOverlay = ({
  String userId,
  String displayName,
  MapAvatarInfo avatar,
  LatLng position,
  List<LatLng> routePoints,
  Color spectrumColor,
  bool isEstimateOnly,
});

int _fnv1a32(String input) {
  var hash = 0x811C9DC5;
  for (final code in input.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0x7FFFFFFF;
  }
  return hash;
}

/// Generates a vivid, deterministic full-spectrum HSL color dynamically from `(userId, eventId)` without hardcoded palettes.
Color resolveSpectrumColorForParticipant({
  required String userId,
  required String eventId,
  int slotIndex = 0,
  int totalCount = 1,
}) {
  final seed = _fnv1a32('$eventId::$userId');
  final eventSeed = _fnv1a32(eventId);
  final step = totalCount > 1 ? 137.50776405 : 0.0;
  final hue = ((eventSeed % 360) + (slotIndex * step) + ((seed % 31) - 15)) % 360.0;
  final saturation = 0.76 + ((seed >> 8) % 15) / 100.0;
  final lightness = 0.42 + ((seed >> 16) % 11) / 100.0;
  return HSLColor.fromAHSL(1.0, hue < 0 ? hue + 360.0 : hue, saturation, lightness).toColor();
}

const int kMaxDisplayedEventSnakes = 10;

Future<List<EventVolunteerParticipant>> _fetchRawEventParticipants({
  required ApiClient? api,
  required Incident incident,
  required String authHeader,
  required Map<String, UserPresencePin> liveById,
}) async {
  final rawParticipants = <EventVolunteerParticipant>[];
  if (api != null) {
    try {
      final res = await api.fetchEventParticipants(eventId: incident.id, authorizationHeader: authHeader);
      final vols = res['volunteers'];
      if (vols is List) {
        for (final item in vols.whereType<Map<dynamic, dynamic>>()) {
          rawParticipants.add(EventVolunteerParticipant.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    } on ApiHttpException catch (err) {
      recordHandledError('ParticipantOverlays', err);
    } on Exception catch (err) {
      recordHandledError('ParticipantOverlays', err);
    }
  }
  if (rawParticipants.isNotEmpty || incident.acceptedVolunteers.isEmpty) return rawParticipants;
  for (final uid in incident.acceptedVolunteers) {
    final pin = liveById[uid];
    if (pin != null) {
      rawParticipants.add(EventVolunteerParticipant(
        userId: uid,
        displayName: pin.username,
        username: pin.username,
        latitude: pin.point.latitude,
        longitude: pin.point.longitude,
      ));
    }
  }
  return rawParticipants;
}

List<({EventVolunteerParticipant p, LatLng pos})> _resolvePositionedParticipants(
  List<EventVolunteerParticipant> rawParticipants,
  Map<String, UserPresencePin> liveById,
  String? skipSelfUserId,
) {
  final positioned = <({EventVolunteerParticipant p, LatLng pos})>[];
  for (final v in rawParticipants) {
    if (v.userId.isEmpty || (skipSelfUserId != null && v.userId == skipSelfUserId)) continue;
    final live = liveById[v.userId];
    final LatLng? pos = live?.point ??
        ((v.latitude != null && v.longitude != null) ? LatLng(v.latitude!, v.longitude!) : null);
    if (pos != null) positioned.add((p: v, pos: pos));
    if (positioned.length >= kMaxDisplayedEventSnakes) break;
  }
  return positioned;
}

Future<ParticipantMapOverlay> _buildSingleParticipantOverlay({
  required EventVolunteerParticipant participant,
  required LatLng pos,
  required int slotIndex,
  required int totalCount,
  required Incident incident,
  required RoutePrefetchCache routeCache,
  required ApiClient? api,
  required String authHeader,
  required Map<String, MapAvatarInfo> directoryAvatars,
}) async {
  final dirAvatar = directoryAvatars[participant.userId] ?? directoryAvatars[participant.username.toLowerCase()];
  final MapAvatarInfo avatar = (
    avatarData: (participant.avatarData != null && participant.avatarData!.isNotEmpty) ? participant.avatarData : dirAvatar?.avatarData,
    avatarColor: (participant.avatarColor != null && participant.avatarColor!.isNotEmpty) ? participant.avatarColor : dirAvatar?.avatarColor,
    identityKey: participant.userId,
  );
  final color = resolveSpectrumColorForParticipant(
    userId: participant.userId,
    eventId: incident.id,
    slotIndex: slotIndex,
    totalCount: totalCount,
  );
  RouteResult? fetched;
  if (api != null) {
    final hdr = authHeader.isEmpty ? null : authHeader;
    fetched = await routeCache.fetchSingleMode(api: api, authHeader: hdr, origin: pos, incident: incident, mode: 'motorcycle');
    if (fetched == null || fetched.estimateOnly) {
      final carFallback = await routeCache.fetchSingleMode(api: api, authHeader: hdr, origin: pos, incident: incident, mode: 'driving');
      if (carFallback != null && !carFallback.estimateOnly) fetched = carFallback;
    }
  }
  final route = fetched ?? buildInstantRouteEstimate(origin: pos, incident: incident, profile: 'motorcycle');
  final pts = route.selectedRoute(0)?.points ?? <LatLng>[pos, LatLng(incident.latitude, incident.longitude)];
  return (
    userId: participant.userId,
    displayName: participant.displayName,
    avatar: avatar,
    position: pos,
    routePoints: pts,
    spectrumColor: color,
    isEstimateOnly: route.estimateOnly,
  );
}

Future<List<ParticipantMapOverlay>> loadParticipantMapOverlays({
  required Incident incident,
  required RoutePrefetchCache routeCache,
  ApiClient? api,
  String authHeader = '',
  Map<String, MapAvatarInfo> directoryAvatars = const {},
  List<UserPresencePin> livePins = const [],
  String? skipSelfUserId,
}) async {
  final liveById = <String, UserPresencePin>{for (final p in livePins) p.userId: p};
  final rawParticipants = await _fetchRawEventParticipants(
    api: api,
    incident: incident,
    authHeader: authHeader,
    liveById: liveById,
  );
  final positioned = _resolvePositionedParticipants(rawParticipants, liveById, skipSelfUserId);
  if (positioned.isEmpty) return const <ParticipantMapOverlay>[];
  return Future.wait([
    for (var idx = 0; idx < positioned.length; idx++)
      _buildSingleParticipantOverlay(
        participant: positioned[idx].p,
        pos: positioned[idx].pos,
        slotIndex: idx,
        totalCount: positioned.length,
        incident: incident,
        routeCache: routeCache,
        api: api,
        authHeader: authHeader,
        directoryAvatars: directoryAvatars,
      ),
  ]);
}
