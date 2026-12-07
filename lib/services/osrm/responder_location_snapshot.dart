import 'package:latlong2/latlong.dart';

List<LatLng> parseRouteLatLngList(List<dynamic>? rawPts) {
  if (rawPts == null) return const [];
  final pts = <LatLng>[];
  for (final p in rawPts) {
    if (p is List && p.length >= 2) {
      pts.add(LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()));
    }
  }
  return pts;
}

class ResponderEntry {
  final String responderId;
  final String? responderName;
  final bool online;
  final LatLng? position;
  final double? distanceM;
  final double? etaS;
  final bool arrived;
  final bool estimateOnly;
  final String? routeSource;
  final bool isSimulated;
  final List<LatLng> points;

  const ResponderEntry({
    required this.responderId,
    required this.online,
    required this.arrived,
    this.responderName,
    this.position,
    this.distanceM,
    this.etaS,
    this.estimateOnly = false,
    this.routeSource,
    this.isSimulated = false,
    this.points = const [],
  });

  factory ResponderEntry.fromJson(Map<String, dynamic> json) {
    final lat = (json['latitude'] as num?)?.toDouble();
    final lng = (json['longitude'] as num?)?.toDouble();
    return ResponderEntry(
      responderId: json['responder_id'] as String? ?? '',
      responderName: json['responder_name'] as String?,
      online: json['online'] == true,
      arrived: json['arrived'] == true,
      position: (lat != null && lng != null) ? LatLng(lat, lng) : null,
      distanceM: (json['distance_m'] as num?)?.toDouble(),
      etaS: (json['eta_s'] as num?)?.toDouble(),
      estimateOnly: json['estimate_only'] == true,
      routeSource: (json['route_source'] ?? json['source']) as String?,
      isSimulated: json['is_simulated'] == true || json['location_source'] == 'simulated',
      points: parseRouteLatLngList(json['points'] as List?),
    );
  }
}

class ResponderLocationSnapshot {
  final bool assigned;
  final bool online;
  final String? responderName;
  final LatLng? position;
  final double? distanceM;
  final double? etaS;
  final bool arrived;
  final bool estimateOnly;
  final String? routeSource;
  final bool isSimulated;
  final List<LatLng> points;
  final List<ResponderEntry> responders;

  const ResponderLocationSnapshot({
    required this.assigned,
    required this.online,
    required this.arrived,
    this.responderName,
    this.position,
    this.distanceM,
    this.etaS,
    this.estimateOnly = false,
    this.routeSource,
    this.isSimulated = false,
    this.points = const [],
    this.responders = const [],
  });

  factory ResponderLocationSnapshot.fromJson(Map<String, dynamic> json) {
    final lat = (json['latitude'] as num?)?.toDouble();
    final lng = (json['longitude'] as num?)?.toDouble();
    final rawResponders = json['responders'];
    final parsedResponders = rawResponders is List
        ? rawResponders
              .whereType<Map<dynamic, dynamic>>()
              .map((m) => ResponderEntry.fromJson(Map<String, dynamic>.from(m)))
              .toList()
        : const <ResponderEntry>[];
    return ResponderLocationSnapshot(
      assigned: json['assigned'] == true,
      online: json['online'] == true,
      arrived: json['arrived'] == true,
      responderName: json['responder_name'] as String?,
      position: (lat != null && lng != null) ? LatLng(lat, lng) : null,
      distanceM: (json['distance_m'] as num?)?.toDouble(),
      etaS: (json['eta_s'] as num?)?.toDouble(),
      estimateOnly: json['estimate_only'] == true,
      routeSource: (json['route_source'] ?? json['source']) as String?,
      isSimulated: json['is_simulated'] == true || json['location_source'] == 'simulated',
      points: parseRouteLatLngList(json['points'] as List?),
      responders: parsedResponders,
    );
  }
}
