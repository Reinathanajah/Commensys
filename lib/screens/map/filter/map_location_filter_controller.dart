import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../../models/incident.dart';
import '../../../services/api_client.dart';
import '../../../services/app_error_logger.dart';
import '../../../services/auth_session_service.dart';
import '../../../services/live_location_controller.dart';
import 'map_location_filter_state.dart';

typedef MapFilterFocusCallback = void Function(LatLng center, double zoom, List<double>? bbox);

class MapLocationFilterController extends ChangeNotifier {
  final ApiClient? api;
  final AuthSessionService? authSession;
  final LiveLocationController? liveLocation;
  final LatLng? Function()? fallbackPointProvider;
  MapFilterFocusCallback? onFocusRequested;

  MapLocationFilterState _state = const MapLocationFilterState();
  bool _initialized = false;
  int _reqSeq = 0;

  MapLocationFilterController({
    this.api,
    this.authSession,
    this.liveLocation,
    this.fallbackPointProvider,
    this.onFocusRequested,
  });

  MapLocationFilterState get state => _state;
  String get _auth => authSession?.currentSession?.authorizationHeader ?? '';

  Future<void> ensureInitialized() async {
    if (_initialized || api == null) return;
    _initialized = true;
    try {
      final results = await Future.wait([
        api!.fetchWilayahProvinces(authorizationHeader: _auth),
        api!.fetchWilayahRegencies(provinceId: _state.provinceId, authorizationHeader: _auth),
      ]);
      final provs = results[0].map(WilayahOption.fromMap).where((o) => o.id.isNotEmpty).toList();
      final regs = results[1].map(WilayahOption.fromMap).where((o) => o.id.isNotEmpty).toList();
      _state = _state.withLists(provinces: provs, regencies: _state.provinceId.isEmpty ? regs : _state.regencies);
      notifyListeners();
    } on Exception catch (err) {
      _initialized = false;
      recordHandledError('MapFilter.init', err);
    }
  }

  WilayahOption? _findById(List<WilayahOption> list, String id) {
    for (final item in list) {
      if (item.id == id) return item;
    }
    return null;
  }

  double _radiusToZoom(double m) => m <= 2500 ? 14 : (m <= 6000 ? 13 : (m <= 12000 ? 12 : 11));

  Future<List<WilayahOption>> _loadSafe(Future<List<Map<String, dynamic>>> Function() fn, String tag) async {
    try {
      return (await fn()).map(WilayahOption.fromMap).where((o) => o.id.isNotEmpty).toList();
    } on Exception catch (err) {
      recordHandledError(tag, err);
      return const [];
    }
  }

  Future<void> selectProvince(String id) async {
    final item = _findById(_state.provinces, id);
    _state = MapLocationFilterState(
      provinceId: id, provinceName: item?.name ?? '',
      provinces: _state.provinces, regencies: _state.regencies,
    );
    notifyListeners();
    if (api != null) {
      final regs = await _loadSafe(() => api!.fetchWilayahRegencies(provinceId: id, authorizationHeader: _auth), 'MapFilter.regencies');
      _state = _state.withLists(regencies: regs);
      notifyListeners();
    }
    await _applyAndFetch();
  }

  Future<void> selectRegency(String id) async {
    final item = _findById(_state.regencies, id);
    var provId = _state.provinceId, provName = _state.provinceName;
    if (item != null && item.parentId.isNotEmpty && item.parentId != provId) {
      provId = item.parentId;
      provName = _findById(_state.provinces, provId)?.name ?? provName;
    }
    _state = MapLocationFilterState(
      provinceId: provId, provinceName: provName, regencyId: id, regencyName: item?.name ?? '',
      provinces: _state.provinces, regencies: _state.regencies,
    );
    notifyListeners();
    if (api != null && id.isNotEmpty) {
      final dists = await _loadSafe(() => api!.fetchWilayahDistricts(regencyId: id, authorizationHeader: _auth), 'MapFilter.districts');
      _state = _state.withLists(districts: dists);
      notifyListeners();
    }
    await _applyAndFetch();
  }

  Future<void> selectDistrict(String id) async {
    final item = _findById(_state.districts, id);
    _state = MapLocationFilterState(
      provinceId: _state.provinceId, provinceName: _state.provinceName,
      regencyId: _state.regencyId, regencyName: _state.regencyName,
      districtId: id, districtName: item?.name ?? '',
      outerDistanceM: _state.outerDistanceM,
      provinces: _state.provinces, regencies: _state.regencies, districts: _state.districts,
    );
    notifyListeners();
    if (api != null && id.isNotEmpty) {
      final vills = await _loadSafe(() => api!.fetchWilayahVillages(districtId: id, authorizationHeader: _auth), 'MapFilter.villages');
      _state = _state.withLists(villages: vills);
      notifyListeners();
    }
    await _applyAndFetch();
  }

  Future<void> selectVillage(String id) async {
    final item = _findById(_state.villages, id);
    _state = MapLocationFilterState(
      provinceId: _state.provinceId, provinceName: _state.provinceName,
      regencyId: _state.regencyId, regencyName: _state.regencyName,
      districtId: _state.districtId, districtName: _state.districtName,
      villageId: id, villageName: item?.name ?? '',
      outerDistanceM: _state.outerDistanceM,
      provinces: _state.provinces, regencies: _state.regencies, districts: _state.districts, villages: _state.villages,
    );
    notifyListeners();
    await _applyAndFetch();
  }

  Future<void> toggleAutoLocate() async {
    if (_state.hasWilayah) return;
    if (_state.autoLocateEnabled) {
      await clearAll();
      return;
    }
    _state = MapLocationFilterState(
      autoLocateEnabled: true, isAutoLocating: true, radiusM: '5000',
      provinces: _state.provinces, regencies: _state.regencies,
    );
    notifyListeners();
    await _applyAndFetch();
  }

  Future<void> selectRadius(String meters) async {
    if (!_state.autoLocateEnabled) return;
    _state = _state.withResolved(radiusM: meters.isEmpty ? '5000' : meters);
    notifyListeners();
    await _applyAndFetch();
  }

  Future<void> selectOuterDistance(String meters) async {
    if (!_state.hasSubCity) return;
    _state = _state.withResolved(outerDistanceM: meters);
    notifyListeners();
    await _applyAndFetch();
  }

  Future<void> clearAll() async {
    ++_reqSeq;
    _state = MapLocationFilterState(provinces: _state.provinces, regencies: _state.regencies);
    notifyListeners();
  }

  Future<void> _resolveAutoLocate(int seq) async {
    final rad = double.tryParse(_state.radiusM) ?? 5000.0;
    final localPt = liveLocation?.currentPoint ?? fallbackPointProvider?.call();
    double? lat = _state.centerLat ?? localPt?.latitude;
    double? lng = _state.centerLng ?? localPt?.longitude;
    String label = _state.resolvedLabel;
    if (api != null && (lat == null || lng == null || label.isEmpty)) {
      try {
        final res = await api!.autoLocateDevice(browserLat: lat, browserLng: lng, authorizationHeader: _auth);
        if (seq != _reqSeq) return;
        if (res['resolved'] == true && res['lat'] is num && res['lng'] is num) {
          lat = (res['lat'] as num).toDouble();
          lng = (res['lng'] as num).toDouble();
          label = '${res['label'] ?? ''}'.trim();
        }
      } on Exception catch (err) {
        recordHandledError('MapFilter.autoLocate', err);
      }
    }
    if (seq != _reqSeq) return;
    if (lat == null || lng == null) {
      _state = _state.withResolved(autoLocateEnabled: false, isAutoLocating: false, radiusM: '');
      notifyListeners();
      return;
    }
    _state = _state.withResolved(
      isAutoLocating: false, centerLat: lat, centerLng: lng, zoom: _radiusToZoom(rad),
      effectiveRadiusM: rad, resolvedLevel: 'radius', resolvedLabel: label.isEmpty ? 'Lokasi Perangkat Aktif' : label,
    );
    notifyListeners();
  }

  Future<void> _resolveWilayah(int seq) async {
    final outer = double.tryParse(_state.outerDistanceM);
    if (api != null) {
      try {
        final res = await api!.resolveWilayahScope(
          provinceId: _state.provinceId, provinceName: _state.provinceName,
          regencyId: _state.regencyId, regencyName: _state.regencyName,
          districtId: _state.districtId, districtName: _state.districtName,
          villageId: _state.villageId, villageName: _state.villageName,
          radiusM: outer, authorizationHeader: _auth,
        );
        if (seq != _reqSeq) return;
        if (res['resolved'] == true && res['lat'] is num && res['lng'] is num) {
          final bbox = parseWilayahBbox(res['bbox']);
          _state = _state.withResolved(
            centerLat: (res['lat'] as num).toDouble(), centerLng: (res['lng'] as num).toDouble(),
            zoom: (res['zoom'] as num?)?.toDouble() ?? 12.0,
            effectiveRadiusM: (res['effective_radius_m'] as num?)?.toDouble() ?? 25000.0,
            resolvedLevel: '${res['level'] ?? ''}', resolvedLabel: '${res['label'] ?? ''}',
            boundaryRings: parseWilayahBoundaryRings(res['boundary_rings']),
            boundaryBbox: bbox, clearBbox: bbox == null,
          );
          notifyListeners();
          return;
        }
      } on Exception catch (err) {
        recordHandledError('MapFilter.resolveWilayah', err);
      }
    }
    final fallback = _findById(_state.villages, _state.villageId) ?? _findById(_state.districts, _state.districtId) ??
        _findById(_state.regencies, _state.regencyId) ?? _findById(_state.provinces, _state.provinceId);
    if (fallback != null && fallback.lat != null && fallback.lng != null) {
      _state = _state.withResolved(centerLat: fallback.lat, centerLng: fallback.lng, zoom: 12.0, effectiveRadiusM: outer ?? 25000.0, resolvedLabel: fallback.name);
      notifyListeners();
    }
  }

  Future<void> _fetchSpatialIncidents(int seq) async {
    if (api == null || _state.requiresOuterDistance) {
      _state = _state.withServerIncidents(null);
      notifyListeners();
      return;
    }
    try {
      final radM = _state.autoLocateEnabled ? (double.tryParse(_state.radiusM) ?? 5000.0) : (_state.hasSubCity ? double.tryParse(_state.outerDistanceM) : null);
      final regName = [_state.villageName, _state.districtName, _state.regencyName, _state.provinceName].firstWhere((e) => e.isNotEmpty, orElse: () => '');
      final rows = await api!.fetchSpatialIncidents(
        authorizationHeader: _auth, centerLat: _state.centerLat, centerLng: _state.centerLng, radiusM: radM,
        adminLevel: _state.autoLocateEnabled ? 'radius' : _state.resolvedLevel,
        regionName: _state.autoLocateEnabled ? null : regName,
        regionCode: _state.hasSubCity ? (_state.villageId.isNotEmpty ? _state.villageId : _state.districtId) : null,
      );
      if (seq != _reqSeq) return;
      _state = _state.withServerIncidents(rows.map(Incident.fromMap).toList(growable: false));
      notifyListeners();
    } on Exception catch (err) {
      recordHandledError('MapFilter.incidents', err);
    }
  }

  Future<void> _applyAndFetch() async {
    final seq = ++_reqSeq;
    if (!_state.hasActiveFilter) {
      _state = _state.withResolved(clearCoords: true, boundaryRings: const [], clearBbox: true).withServerIncidents(null);
      notifyListeners();
      return;
    }
    if (_state.autoLocateEnabled) {
      await _resolveAutoLocate(seq);
    } else {
      await _resolveWilayah(seq);
    }
    if (seq != _reqSeq) return;
    if (_state.centerLat != null && _state.centerLng != null) {
      onFocusRequested?.call(LatLng(_state.centerLat!, _state.centerLng!), _state.zoom ?? 12.5, _state.boundaryBbox);
    }
    await _fetchSpatialIncidents(seq);
  }
}
