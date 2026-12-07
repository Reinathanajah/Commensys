import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';
import '../../services/live_location_controller.dart';
import '../../theme/app_tokens.dart';
import 'osm_avatar_pin.dart';
import 'osm_cluster_layers.dart';
import 'participant_marker_pin.dart';

/// Builds thick Navy Blue route polylines, 25m arrival threshold circle, and live responder/user/incident marker layers.
class OsmMapNavigationLayers {
  static const Color kRouteNavyColor = AppTokens.navyCanvasMid;
  static const double kRouteStrokeWidth = 6.0;

  const OsmMapNavigationLayers._();

  static MapAvatarInfo? _lookupPosterAvatar(Incident inc, Map<String, MapAvatarInfo> directoryAvatars, MapAvatarInfo? selfAvatar) {
    final ref = inc.reporterRef?.trim() ?? '';
    final name = inc.reporterName.trim().toLowerCase();
    return (ref.isNotEmpty ? directoryAvatars[ref] : null) ??
        (name.isNotEmpty ? directoryAvatars[name] : null) ??
        ((ref.isNotEmpty && ref == selfAvatar?.identityKey) ? selfAvatar : null);
  }

  static Marker _buildUserPinMarker(
    UserPresencePin pin,
    MapAvatarInfo? selfAvatar,
    Map<String, MapAvatarInfo> directoryAvatars,
  ) {
    final fallback = (avatarData: null, avatarColor: null, identityKey: pin.userId.isNotEmpty ? pin.userId : pin.username);
    final info = pin.isSelf
        ? (selfAvatar ?? directoryAvatars[pin.userId] ?? fallback)
        : (directoryAvatars[pin.userId] ?? directoryAvatars[pin.username.toLowerCase()] ?? fallback);
    final label = pin.isSelf ? 'Pin User Anda: ${pin.username}' : 'Pin User: ${pin.username}';
    final size = pin.isSelf ? 44.0 : 38.0;
    return Marker(
      point: pin.point,
      width: size,
      height: size,
      child: pin.isSelf
          ? buildSelfAvatarCircleMarker(label: label, avatar: info)
          : buildPeerAvatarCircleMarker(username: pin.username, label: label, avatar: info),
    );
  }

  static Marker _buildIncidentPinMarker({
    required Incident inc,
    required bool isFocused,
    required double unfocusedOpacity,
    required Map<String, MapAvatarInfo> directoryAvatars,
    required MapAvatarInfo? selfAvatar,
    required ValueChanged<Incident>? onTapIncident,
  }) {
    final core = buildIncidentAlertWithPosterMarker(
      incident: inc,
      isFocused: isFocused,
      posterAvatar: _lookupPosterAvatar(inc, directoryAvatars, selfAvatar),
      onTap: onTapIncident == null ? null : () => onTapIncident(inc),
    );
    return Marker(
      point: LatLng(inc.latitude, inc.longitude),
      width: isFocused ? 72 : 50,
      height: isFocused ? 72 : 50,
      child: isFocused
          ? core
          : Opacity(key: Key('map_unfocused_incident_opacity_${inc.id}'), opacity: unfocusedOpacity, child: core),
    );
  }

  static Marker _buildStandaloneMarker(LatLng marker, String label, bool asSelfAvatar, MapAvatarInfo? selfAvatar) => Marker(
    point: marker,
    width: asSelfAvatar ? 44 : 48,
    height: asSelfAvatar ? 44 : 48,
    child: asSelfAvatar
        ? buildSelfAvatarCircleMarker(label: label, avatar: selfAvatar)
        : Semantics(container: true, label: label, child: const Icon(Icons.location_on, size: 42, color: Colors.red)),
  );

  static List<Marker> buildStandardMarkers({
    required List<UserPresencePin> userPins,
    required List<Incident> incidentPins,
    required LatLng? marker,
    required String markerLabel,
    ValueChanged<Incident>? onTapIncident,
    MapAvatarInfo? selfAvatar,
    Map<String, MapAvatarInfo> directoryAvatars = const {},
    bool markerAsSelfAvatar = false,
    String? focusedIncidentId,
    bool dimUnfocusedIncidents = false,
    List<MapParticipantPinData> participantPins = const [],
  }) {
    final hasSelfPin = userPins.any((p) => p.isSelf);
    final partIds = {for (final p in participantPins) p.userId};
    final visibleUsers = userPins.where((p) => p.isSelf || !partIds.contains(p.userId));
    final hasFocus = focusedIncidentId != null && incidentPins.any((i) => i.id == focusedIncidentId);
    final unfocusedOpacity = !hasFocus ? 1.0 : (dimUnfocusedIncidents ? 0.30 : 0.58);
    return [
      for (final inc in incidentPins.where((i) => i.id != focusedIncidentId))
        _buildIncidentPinMarker(
          inc: inc,
          isFocused: false,
          unfocusedOpacity: unfocusedOpacity,
          directoryAvatars: directoryAvatars,
          selfAvatar: selfAvatar,
          onTapIncident: onTapIncident,
        ),
      for (final pin in visibleUsers) _buildUserPinMarker(pin, selfAvatar, directoryAvatars),
      for (final p in participantPins)
        Marker(
          point: p.point,
          width: 56,
          height: 56,
          child: buildParticipantAvatarCircleMarker(userId: p.userId, displayName: p.displayName, spectrumColor: p.color, avatar: p.avatar),
        ),
      if (marker != null && !(markerAsSelfAvatar && hasSelfPin))
        _buildStandaloneMarker(marker, markerLabel, markerAsSelfAvatar, selfAvatar),
      for (final inc in incidentPins.where((i) => i.id == focusedIncidentId))
        _buildIncidentPinMarker(
          inc: inc,
          isFocused: true,
          unfocusedOpacity: unfocusedOpacity,
          directoryAvatars: directoryAvatars,
          selfAvatar: selfAvatar,
          onTapIncident: onTapIncident,
        ),
    ];
  }

  static List<CircleMarker> buildClusterCircles(List<Incident> incidentPins, {double radiusM = 150.0}) =>
      buildOsmClusterCircles(incidentPins, radiusM: radiusM);

  static List<Widget> _buildFilterLayers(
    List<List<LatLng>> filterPolygonRings,
    ({LatLng center, double radiusM, bool hasPolygon})? filterRadiusCircle,
  ) {
    final filterPolygons = <Polygon>[
      for (final ring in filterPolygonRings)
        if (ring.length >= 3)
          Polygon(points: ring, color: const Color(0x2EDC2626), borderStrokeWidth: 0.0, borderColor: Colors.transparent),
    ];
    return [
      if (filterPolygons.isNotEmpty) PolygonLayer(polygons: filterPolygons),
      if (filterRadiusCircle != null && filterRadiusCircle.radiusM > 0)
        CircleLayer(circles: [
          CircleMarker(
            point: filterRadiusCircle.center,
            radius: filterRadiusCircle.radiusM,
            useRadiusInMeter: true,
            color: filterRadiusCircle.hasPolygon ? const Color(0x1A2563EB) : const Color(0x282563EB),
            borderStrokeWidth: 0.0,
            borderColor: Colors.transparent,
          ),
        ]),
    ];
  }

  static List<Widget> build({
    List<LatLng> routePoints = const [],
    bool routeIsEstimateOnly = false,
    List<List<LatLng>> alternativeRoutes = const [],
    List<({List<LatLng> points, Color color, bool isEstimateOnly})> participantRoutes = const [],
    List<Incident> incidentPins = const [],
    LatLng? destination,
    double? arrivalRadiusM,
    LatLng? responderPoint,
    String responderLabel = 'Relawan',
    List<({LatLng point, String label})> extraResponderPins = const [],
    ({LatLng center, double radiusM, bool hasPolygon})? filterRadiusCircle,
    List<List<LatLng>> filterPolygonRings = const [],
  }) {
    final clusterCircles = buildClusterCircles(incidentPins);
    final polylines = <Polyline>[
      for (final alt in alternativeRoutes)
        if (alt.length >= 2) Polyline(points: alt, color: const Color(0xFF94A3B8).withValues(alpha: 0.6), strokeWidth: 3.0),
      for (final pr in participantRoutes)
        if (pr.points.length >= 2)
          Polyline(
            points: pr.points,
            color: pr.isEstimateOnly ? pr.color.withValues(alpha: 0.72) : pr.color,
            strokeWidth: pr.isEstimateOnly ? 3.5 : 4.5,
            isDotted: pr.isEstimateOnly,
            borderColor: Colors.white.withValues(alpha: 0.92), borderStrokeWidth: 1.5,
            strokeCap: StrokeCap.round, strokeJoin: StrokeJoin.round,
          ),
      if (routePoints.length >= 2)
        Polyline(
          points: routePoints,
          color: routeIsEstimateOnly ? const Color(0xFF475569).withValues(alpha: 0.90) : kRouteNavyColor,
          strokeWidth: routeIsEstimateOnly ? 4.5 : kRouteStrokeWidth,
          isDotted: routeIsEstimateOnly,
          borderColor: Colors.white.withValues(alpha: 0.92), borderStrokeWidth: 2.0,
          strokeCap: StrokeCap.round, strokeJoin: StrokeJoin.round,
        ),
    ];
    final responderMarkers = <Marker>[
      if (responderPoint != null) buildResponderNavigationMarker(responderPoint, responderLabel),
      for (final pin in extraResponderPins) buildResponderNavigationMarker(pin.point, pin.label),
    ];

    return [
      ..._buildFilterLayers(filterPolygonRings, filterRadiusCircle),
      if (clusterCircles.isNotEmpty) CircleLayer(circles: clusterCircles),
      if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
      if (destination != null && arrivalRadiusM != null && arrivalRadiusM > 0)
        CircleLayer(circles: [
          CircleMarker(
            point: destination, radius: arrivalRadiusM, useRadiusInMeter: true,
            color: const Color(0x3310B981), borderColor: const Color(0xFF10B981), borderStrokeWidth: 1.5,
          ),
        ]),
      if (responderMarkers.isNotEmpty) MarkerLayer(markers: responderMarkers),
    ];
  }
}
