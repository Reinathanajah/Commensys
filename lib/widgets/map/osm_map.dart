import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';
import '../../services/live_location_controller.dart';
import 'osm_avatar_pin.dart';
import 'osm_map_layers.dart';
import 'participant_marker_pin.dart';

const initialMapCenter = LatLng(-6.36, 106.83);

const int kOsmInteractiveFlags = InteractiveFlag.drag |
    InteractiveFlag.pinchZoom |
    InteractiveFlag.pinchMove |
    InteractiveFlag.doubleTapZoom |
    InteractiveFlag.doubleTapDragZoom |
    InteractiveFlag.scrollWheelZoom |
    InteractiveFlag.flingAnimation;

class OsmMap extends StatelessWidget {
  final LatLng center;
  final LatLng? marker;
  final String markerLabel;
  final List<UserPresencePin> userPins;
  final List<Incident> incidentPins;
  final List<LatLng> routePoints;
  final bool routeIsEstimateOnly;
  final List<List<LatLng>> alternativeRoutes;
  final LatLng? responderPoint;
  final String responderLabel;
  final List<({LatLng point, String label})> extraResponderPins;
  final double? arrivalRadiusM;
  final MapController? controller;
  final void Function(LatLng)? onTap;
  final ValueChanged<Incident>? onTapIncident;
  final VoidCallback? onUserPan;
  final VoidCallback onTileError;
  final MapAvatarInfo? selfAvatar;
  final Map<String, MapAvatarInfo> directoryAvatars;
  final bool markerAsSelfAvatar;
  final String? focusedIncidentId;
  final bool dimUnfocusedIncidents;
  final List<MapParticipantPinData> participantPins;
  final List<({List<LatLng> points, Color color, bool isEstimateOnly})> participantRoutes;
  final ({LatLng center, double radiusM, bool hasPolygon})? filterRadiusCircle;
  final List<List<LatLng>> filterPolygonRings;

  const OsmMap({
    super.key,
    required this.center,
    required this.onTileError,
    this.marker,
    this.markerLabel = 'Titik terpilih',
    this.userPins = const [],
    this.incidentPins = const [],
    this.routePoints = const [],
    this.routeIsEstimateOnly = false,
    this.alternativeRoutes = const [],
    this.responderPoint,
    this.responderLabel = 'Relawan',
    this.extraResponderPins = const [],
    this.arrivalRadiusM,
    this.controller,
    this.onTap,
    this.onTapIncident,
    this.onUserPan,
    this.selfAvatar,
    this.directoryAvatars = const {},
    this.markerAsSelfAvatar = false,
    this.focusedIncidentId,
    this.dimUnfocusedIncidents = false,
    this.participantPins = const [],
    this.participantRoutes = const [],
    this.filterRadiusCircle,
    this.filterPolygonRings = const [],
  });

  @override
  Widget build(BuildContext context) {
    final markers = OsmMapNavigationLayers.buildStandardMarkers(
      userPins: userPins,
      incidentPins: incidentPins,
      marker: marker,
      markerLabel: markerLabel,
      onTapIncident: onTapIncident,
      selfAvatar: selfAvatar,
      directoryAvatars: directoryAvatars,
      markerAsSelfAvatar: markerAsSelfAvatar,
      focusedIncidentId: focusedIncidentId,
      dimUnfocusedIncidents: dimUnfocusedIncidents,
      participantPins: participantPins,
    );

    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: center,
        initialZoom: 13,
        minZoom: 3.0,
        maxZoom: 19.0,
        interactionOptions: const InteractionOptions(flags: kOsmInteractiveFlags, pinchZoomThreshold: 0.2, pinchMoveThreshold: 20.0, scrollWheelVelocity: 0.005),
        onTap: onTap == null ? null : (_, point) => onTap!(point),
        onPositionChanged: onUserPan == null ? null : (_, hasGesture) { if (hasGesture) onUserPan!(); },
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.commencys.app',
          errorTileCallback: (_, __, ___) => WidgetsBinding.instance.addPostFrameCallback((_) => onTileError()),
        ),
        ...OsmMapNavigationLayers.build(
          routePoints: routePoints, routeIsEstimateOnly: routeIsEstimateOnly, alternativeRoutes: alternativeRoutes, participantRoutes: participantRoutes,
          incidentPins: incidentPins, destination: marker, arrivalRadiusM: arrivalRadiusM,
          responderPoint: responderPoint, responderLabel: responderLabel, extraResponderPins: extraResponderPins,
          filterRadiusCircle: filterRadiusCircle, filterPolygonRings: filterPolygonRings,
        ),
        if (markers.isNotEmpty) MarkerLayer(markers: markers),
      ],
    );
  }
}

class OsmAttribution extends StatelessWidget {
  const OsmAttribution({super.key});

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomRight,
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.85),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          '© OpenStreetMap contributors',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11),
        ),
      ),
    ),
  );
}
