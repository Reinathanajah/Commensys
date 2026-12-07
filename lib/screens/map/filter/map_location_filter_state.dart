import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import '../../../models/incident.dart';

const List<(String value, String label)> kMapRadiusOptions = [
  ('2000', '2 km'),
  ('5000', '5 km'),
  ('10000', '10 km'),
  ('15000', '15 km'),
];

const List<(String value, String label)> kMapOuterDistanceOptions = [
  ('2000', '2 km'),
  ('5000', '5 km'),
  ('10000', '10 km'),
];

class WilayahOption {
  final String id, name, parentId;
  final double? lat, lng;
  const WilayahOption({required this.id, required this.name, this.parentId = '', this.lat, this.lng});

  factory WilayahOption.fromMap(Map<String, dynamic> map) {
    final rawLat = map['lat'], rawLng = map['lng'];
    return WilayahOption(
      id: '${map['id'] ?? ''}'.trim(),
      name: '${map['name'] ?? map['id'] ?? ''}'.trim(),
      parentId: '${map['parent_id'] ?? ''}'.trim(),
      lat: rawLat is num ? rawLat.toDouble() : double.tryParse('$rawLat'),
      lng: rawLng is num ? rawLng.toDouble() : double.tryParse('$rawLng'),
    );
  }
}

class MapLocationFilterState {
  final String provinceId, provinceName, regencyId, regencyName, districtId, districtName, villageId, villageName;
  final bool autoLocateEnabled, isAutoLocating;
  final String radiusM, outerDistanceM, resolvedLevel, resolvedLabel;
  final double? centerLat, centerLng, zoom, effectiveRadiusM;
  final List<List<LatLng>> boundaryRings;
  final List<double>? boundaryBbox;
  final List<WilayahOption> provinces, regencies, districts, villages;
  final List<Incident>? serverFilteredIncidents;

  const MapLocationFilterState({
    this.provinceId = '', this.provinceName = '',
    this.regencyId = '', this.regencyName = '',
    this.districtId = '', this.districtName = '',
    this.villageId = '', this.villageName = '',
    this.autoLocateEnabled = false, this.isAutoLocating = false,
    this.radiusM = '', this.outerDistanceM = '',
    this.centerLat, this.centerLng, this.zoom, this.effectiveRadiusM,
    this.resolvedLevel = '', this.resolvedLabel = '',
    this.boundaryRings = const [], this.boundaryBbox,
    this.provinces = const [], this.regencies = const [],
    this.districts = const [], this.villages = const [],
    this.serverFilteredIncidents,
  });

  bool get hasSubCity => villageId.isNotEmpty || districtId.isNotEmpty;
  bool get hasWilayah => hasSubCity || regencyId.isNotEmpty || provinceId.isNotEmpty;
  bool get hasActiveFilter => hasWilayah || autoLocateEnabled;
  bool get requiresOuterDistance => !autoLocateEnabled && hasSubCity && outerDistanceM.isEmpty;

  ({LatLng center, double radiusM, bool hasPolygon})? get overlayCircle {
    if (!hasActiveFilter || centerLat == null || centerLng == null) return null;
    final outer = double.tryParse(outerDistanceM);
    final rad = double.tryParse(radiusM);
    final eff = (outer != null && outer > 0)
        ? outer
        : ((rad != null && rad > 0) ? rad : (boundaryRings.isEmpty ? (effectiveRadiusM ?? 0.0) : 0.0));
    if (eff <= 0 || eff > 500000) return null;
    return (center: LatLng(centerLat!, centerLng!), radiusM: eff, hasPolygon: boundaryRings.isNotEmpty);
  }

  MapLocationFilterState withLists({
    List<WilayahOption>? provinces,
    List<WilayahOption>? regencies,
    List<WilayahOption>? districts,
    List<WilayahOption>? villages,
  }) => MapLocationFilterState(
    provinceId: provinceId, provinceName: provinceName, regencyId: regencyId, regencyName: regencyName,
    districtId: districtId, districtName: districtName, villageId: villageId, villageName: villageName,
    autoLocateEnabled: autoLocateEnabled, isAutoLocating: isAutoLocating,
    radiusM: radiusM, outerDistanceM: outerDistanceM,
    centerLat: centerLat, centerLng: centerLng, zoom: zoom, effectiveRadiusM: effectiveRadiusM,
    resolvedLevel: resolvedLevel, resolvedLabel: resolvedLabel,
    boundaryRings: boundaryRings, boundaryBbox: boundaryBbox,
    provinces: provinces ?? this.provinces, regencies: regencies ?? this.regencies,
    districts: districts ?? this.districts, villages: villages ?? this.villages,
    serverFilteredIncidents: serverFilteredIncidents,
  );

  MapLocationFilterState withResolved({
    bool? autoLocateEnabled,
    bool? isAutoLocating,
    String? radiusM,
    String? outerDistanceM,
    double? centerLat,
    double? centerLng,
    double? zoom,
    double? effectiveRadiusM,
    bool clearCoords = false,
    String? resolvedLevel,
    String? resolvedLabel,
    List<List<LatLng>>? boundaryRings,
    List<double>? boundaryBbox,
    bool clearBbox = false,
  }) => MapLocationFilterState(
    provinceId: provinceId, provinceName: provinceName, regencyId: regencyId, regencyName: regencyName,
    districtId: districtId, districtName: districtName, villageId: villageId, villageName: villageName,
    autoLocateEnabled: autoLocateEnabled ?? this.autoLocateEnabled,
    isAutoLocating: isAutoLocating ?? this.isAutoLocating,
    radiusM: radiusM ?? this.radiusM,
    outerDistanceM: outerDistanceM ?? this.outerDistanceM,
    centerLat: clearCoords ? null : (centerLat ?? this.centerLat),
    centerLng: clearCoords ? null : (centerLng ?? this.centerLng),
    zoom: clearCoords ? null : (zoom ?? this.zoom),
    effectiveRadiusM: clearCoords ? null : (effectiveRadiusM ?? this.effectiveRadiusM),
    resolvedLevel: resolvedLevel ?? this.resolvedLevel,
    resolvedLabel: resolvedLabel ?? this.resolvedLabel,
    boundaryRings: boundaryRings ?? this.boundaryRings,
    boundaryBbox: clearBbox ? null : (boundaryBbox ?? this.boundaryBbox),
    provinces: provinces, regencies: regencies, districts: districts, villages: villages,
    serverFilteredIncidents: serverFilteredIncidents,
  );

  MapLocationFilterState withServerIncidents(List<Incident>? items) => MapLocationFilterState(
    provinceId: provinceId, provinceName: provinceName, regencyId: regencyId, regencyName: regencyName,
    districtId: districtId, districtName: districtName, villageId: villageId, villageName: villageName,
    autoLocateEnabled: autoLocateEnabled, isAutoLocating: isAutoLocating,
    radiusM: radiusM, outerDistanceM: outerDistanceM,
    centerLat: centerLat, centerLng: centerLng, zoom: zoom, effectiveRadiusM: effectiveRadiusM,
    resolvedLevel: resolvedLevel, resolvedLabel: resolvedLabel,
    boundaryRings: boundaryRings, boundaryBbox: boundaryBbox,
    provinces: provinces, regencies: regencies, districts: districts, villages: villages,
    serverFilteredIncidents: items,
  );
}

List<List<LatLng>> parseWilayahBoundaryRings(dynamic rawRings) {
  if (rawRings is! List) return const [];
  final out = <List<LatLng>>[];
  for (final ring in rawRings) {
    if (ring is! List) continue;
    final pts = <LatLng>[
      for (final pt in ring)
        if (pt is List && pt.length >= 2 && pt[0] is num && pt[1] is num)
          LatLng((pt[0] as num).toDouble(), (pt[1] as num).toDouble()),
    ];
    if (pts.length >= 3) out.add(pts);
  }
  return out;
}

List<double>? parseWilayahBbox(dynamic raw) {
  if (raw is! List || raw.length != 4) return null;
  final vals = <double>[];
  for (final x in raw) {
    if (x is! num) return null;
    vals.add(x.toDouble());
  }
  return vals;
}

double _haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180.0;
  final dLng = (lng2 - lng1) * math.pi / 180.0;
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1 * math.pi / 180.0) * math.cos(lat2 * math.pi / 180.0) * math.pow(math.sin(dLng / 2), 2);
  return r * 2 * math.asin(math.min(1.0, math.sqrt(a.toDouble())));
}

List<Incident> filterIncidentsByLocationState(List<Incident> source, MapLocationFilterState state) {
  if (!state.hasActiveFilter) return source;
  if (state.requiresOuterDistance) return const <Incident>[];
  if (state.serverFilteredIncidents != null) return state.serverFilteredIncidents!;

  final cLat = state.centerLat;
  final cLng = state.centerLng;
  final rad = double.tryParse(state.outerDistanceM) ?? double.tryParse(state.radiusM) ?? state.effectiveRadiusM;
  final nameNeedle = [state.villageName, state.districtName, state.regencyName, state.provinceName]
      .firstWhere((e) => e.trim().isNotEmpty, orElse: () => '')
      .toLowerCase();

  return source.where((inc) {
    if (cLat != null && cLng != null && rad != null && rad > 0) {
      if (_haversineMeters(cLat, cLng, inc.latitude, inc.longitude) <= rad) return true;
      if (state.autoLocateEnabled || state.hasSubCity) return false;
    }
    return nameNeedle.isNotEmpty && inc.locationName.toLowerCase().contains(nameNeedle);
  }).toList(growable: false);
}
