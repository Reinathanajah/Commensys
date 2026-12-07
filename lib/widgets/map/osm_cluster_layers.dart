import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';

List<CircleMarker> buildOsmClusterCircles(
  List<Incident> incidentPins, {
  double radiusM = 150.0,
}) {
  final grouped = <String, List<Incident>>{};
  for (final inc in incidentPins) {
    final cid = inc.clusterId?.trim() ?? '';
    if (cid.isNotEmpty) grouped.putIfAbsent(cid, () => []).add(inc);
  }
  return [
    for (final members in grouped.values)
      if (members.length >= 2)
        CircleMarker(
          point: LatLng(
            members.fold<double>(0.0, (s, i) => s + i.latitude) /
                members.length,
            members.fold<double>(0.0, (s, i) => s + i.longitude) /
                members.length,
          ),
          radius: radiusM,
          useRadiusInMeter: true,
          color: const Color(0x1FEF4444),
          borderColor: const Color(0xFFDC2626),
          borderStrokeWidth: 1.5,
        ),
  ];
}

Marker buildResponderNavigationMarker(
  LatLng responderPoint,
  String responderLabel,
) {
  return Marker(
    point: responderPoint,
    width: 34,
    height: 34,
    child: Semantics(
      container: true,
      label: 'Pin Responder Aktif: $responderLabel',
      excludeSemantics: true,
      child: const Center(
        child: Icon(
          Icons.navigation_rounded,
          size: 24,
          color: Color(0xFF00D2FF),
          shadows: [
            Shadow(color: Color(0xCC0A1938), blurRadius: 4, offset: Offset(0, 1)),
          ],
        ),
      ),
    ),
  );
}
