part of '../api_client.dart';

extension ApiWilayahEndpoints on ApiClient {
  Future<List<Map<String, dynamic>>> fetchWilayahProvinces({String? authorizationHeader}) async {
    final map = await _getMap('/api/geo/wilayah/provinces', authorizationHeader: authorizationHeader);
    return _extractMapItems(map['items']);
  }

  Future<List<Map<String, dynamic>>> fetchWilayahRegencies({
    String provinceId = '',
    String? authorizationHeader,
  }) async {
    final clean = provinceId.trim();
    final path = clean.isEmpty
        ? '/api/geo/wilayah/regencies'
        : '/api/geo/wilayah/regencies/${Uri.encodeComponent(clean)}';
    final map = await _getMap(path, authorizationHeader: authorizationHeader);
    return _extractMapItems(map['items']);
  }

  Future<List<Map<String, dynamic>>> fetchWilayahDistricts({
    required String regencyId,
    String? authorizationHeader,
  }) async {
    final path = '/api/geo/wilayah/districts/${Uri.encodeComponent(regencyId.trim())}';
    final map = await _getMap(path, authorizationHeader: authorizationHeader);
    return _extractMapItems(map['items']);
  }

  Future<List<Map<String, dynamic>>> fetchWilayahVillages({
    required String districtId,
    String? authorizationHeader,
  }) async {
    final path = '/api/geo/wilayah/villages/${Uri.encodeComponent(districtId.trim())}';
    final map = await _getMap(path, authorizationHeader: authorizationHeader);
    return _extractMapItems(map['items']);
  }

  Future<Map<String, dynamic>> resolveWilayahScope({
    String provinceId = '',
    String provinceName = '',
    String regencyId = '',
    String regencyName = '',
    String districtId = '',
    String districtName = '',
    String villageId = '',
    String villageName = '',
    double? radiusM,
    String? authorizationHeader,
  }) {
    final params = <String, String>{
      if (provinceId.isNotEmpty) 'province_id': provinceId,
      if (provinceName.isNotEmpty) 'province_name': provinceName,
      if (regencyId.isNotEmpty) 'regency_id': regencyId,
      if (regencyName.isNotEmpty) 'regency_name': regencyName,
      if (districtId.isNotEmpty) 'district_id': districtId,
      if (districtName.isNotEmpty) 'district_name': districtName,
      if (villageId.isNotEmpty) 'village_id': villageId,
      if (villageName.isNotEmpty) 'village_name': villageName,
      if (radiusM != null && radiusM > 0) 'radius_m': '$radiusM',
    };
    final path = Uri(path: '/api/geo/wilayah/resolve', queryParameters: params).toString();
    return _getMap(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> autoLocateDevice({
    double? browserLat,
    double? browserLng,
    double? browserAccuracyM,
    String? authorizationHeader,
  }) {
    final body = <String, dynamic>{
      if (browserLat != null) 'browser_lat': browserLat,
      if (browserLng != null) 'browser_lng': browserLng,
      if (browserAccuracyM != null) 'browser_accuracy_m': browserAccuracyM,
    };
    return _postMap('/api/geo/auto-locate', authorizationHeader: authorizationHeader, body: body);
  }

  Future<List<Map<String, dynamic>>> fetchSpatialIncidents({
    required String authorizationHeader,
    double? centerLat,
    double? centerLng,
    double? radiusM,
    String? adminLevel,
    String? regionName,
    String? regionCode,
  }) {
    final params = <String, String>{
      if (centerLat != null) 'center_lat': '$centerLat',
      if (centerLng != null) 'center_lng': '$centerLng',
      if (radiusM != null && radiusM > 0) 'radius_m': '$radiusM',
      if (adminLevel != null && adminLevel.isNotEmpty) 'admin_level': adminLevel,
      if (regionName != null && regionName.isNotEmpty) 'region_name': regionName,
      if (regionCode != null && regionCode.isNotEmpty) 'region_code': regionCode,
    };
    final path = params.isEmpty
        ? '/api/incidents'
        : Uri(path: '/api/incidents', queryParameters: params).toString();
    return _getList(path, authorizationHeader: authorizationHeader);
  }

  List<Map<String, dynamic>> _extractMapItems(dynamic raw) {
    if (raw is List) {
      return raw.whereType<Map<dynamic, dynamic>>().map((m) => Map<String, dynamic>.from(m)).toList();
    }
    return const [];
  }
}

