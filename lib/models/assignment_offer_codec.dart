import 'assignment_offer.dart';
import 'incident.dart';

String? _offerStr(dynamic raw) => raw == null ? null : (raw is String ? raw : raw.toString());

DateTime? _parseOfferDate(dynamic raw) =>
    raw is String ? DateTime.tryParse(raw) : null;

String? _firstOfferStr(List<dynamic> candidates) {
  for (final raw in candidates) {
    final parsed = _offerStr(raw);
    if (parsed != null) return parsed;
  }
  return null;
}

Map<String, dynamic>? _extractLatestOffer(Map<String, dynamic> map) {
  final rawOffers = map['offers'];
  if (rawOffers is List && rawOffers.isNotEmpty && rawOffers.last is Map) {
    return Map<String, dynamic>.from(rawOffers.last as Map);
  }
  return null;
}

({
  int? distanceM,
  int? etaMinutes,
  String? routeDescription,
  List<List<double>>? routeGeometry,
}) _decodeOfferRouting(Map<String, dynamic> map, Incident incident) {
  final rawDistance = map['distance_m_estimate'] ?? map['distance_m'];
  final rawEtaS = map['eta_s'];
  final parsedEta = (map['eta_minutes'] as num?)?.round() ??
      (rawEtaS is num ? (rawEtaS / 60).ceil() : null);
  final routeDesc = _offerStr(map['route_description']) ??
      (incident.locationName.isNotEmpty ? incident.locationName : null);
  final geometry = (map['route_geometry'] as List?)
      ?.map((point) => (point as List).map((v) => (v as num).toDouble()).toList())
      .toList();
  return (
    distanceM: rawDistance is num ? rawDistance.round() : null,
    etaMinutes: parsedEta,
    routeDescription: routeDesc,
    routeGeometry: geometry,
  );
}

AssignmentOffer decodeAssignmentOffer(Map<String, dynamic> map) {
  final nestedIncident = map['incident'] is Map<String, dynamic>
      ? Map<String, dynamic>.from(map['incident'] as Map)
      : null;
  final incident = Incident.fromMap(nestedIncident ?? map);
  final latestOffer = _extractLatestOffer(map);
  final routing = _decodeOfferRouting(map, incident);
  final offerId = _firstOfferStr([
        latestOffer?['id'],
        map['offer_id'],
        if (nestedIncident != null) map['id'],
      ]) ??
      'offer_${incident.id}';
  return AssignmentOffer(
    id: offerId,
    incidentId: _offerStr(map['incident_id']) ?? incident.id,
    volunteerRef: _firstOfferStr([
          map['volunteer_ref'],
          latestOffer?['volunteer_ref'],
          map['offered_to'],
          map['accepted_by'],
        ]) ??
        '',
    offeredBy: _firstOfferStr([map['offered_by'], latestOffer?['offered_by']]) ?? 'system',
    status: _firstOfferStr([map['offer_status'], map['status']]) ?? 'broadcast',
    offeredAt: _parseOfferDate(map['offered_at'] ?? latestOffer?['offered_at']) ?? incident.createdAt,
    respondedAt: _parseOfferDate(map['responded_at'] ?? latestOffer?['responded_at']),
    responseNote: _firstOfferStr([map['response_note'], latestOffer?['response_note']]),
    incident: incident,
    distanceM: routing.distanceM,
    etaMinutes: routing.etaMinutes,
    routeDescription: routing.routeDescription,
    routeGeometry: routing.routeGeometry,
  );
}

Map<String, dynamic> encodeAssignmentOffer(AssignmentOffer offer) => {
  'id': offer.id,
  'incident_id': offer.incidentId,
  'volunteer_ref': offer.volunteerRef,
  'offered_by': offer.offeredBy,
  'status': offer.status,
  'offered_at': offer.offeredAt.toIso8601String(),
  'responded_at': offer.respondedAt?.toIso8601String(),
  'response_note': offer.responseNote,
  'incident': offer.incident.toMap(),
  'distance_m': offer.distanceM,
  'eta_minutes': offer.etaMinutes,
  'route_description': offer.routeDescription,
  'route_geometry': offer.routeGeometry,
};
