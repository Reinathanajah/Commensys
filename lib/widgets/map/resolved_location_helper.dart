import 'dart:math' as math;
import 'package:latlong2/latlong.dart';

import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';

class ResolvedGeoPlace {
  final String id, headline, subtitle, formatted, city, province, selectionToken;
  final double latitude, longitude;
  final bool isVerified;

  const ResolvedGeoPlace({
    required this.id,
    required this.headline,
    required this.subtitle,
    required this.formatted,
    this.city = '',
    this.province = '',
    this.selectionToken = '',
    required this.latitude,
    required this.longitude,
    this.isVerified = true,
  });

  factory ResolvedGeoPlace.fromMap(Map<String, dynamic> map, {LatLng? fallbackPoint}) {
    final lat = (map['lat'] as num?)?.toDouble() ?? (map['latitude'] as num?)?.toDouble() ?? fallbackPoint?.latitude ?? -6.3642;
    final lng = (map['lon'] as num?)?.toDouble() ?? (map['lng'] as num?)?.toDouble() ?? (map['longitude'] as num?)?.toDouble() ?? fallbackPoint?.longitude ?? 106.8286;
    final fmt = (map['formatted'] ?? map['display_name'] ?? '').toString().trim();
    final head = (map['headline'] ?? map['road'] ?? fmt).toString().trim();
    final sub = (map['subtitle'] ?? '').toString().trim();
    return ResolvedGeoPlace(
      id: (map['id'] ?? 'geo-${lat.toStringAsFixed(4)}').toString(),
      headline: head,
      subtitle: sub,
      formatted: fmt.isNotEmpty ? fmt : [head, sub].where((s) => s.isNotEmpty).join(', '),
      city: (map['city'] ?? '').toString().trim(),
      province: (map['province'] ?? '').toString().trim(),
      selectionToken: (map['selection_token'] ?? map['selectionToken'] ?? '').toString().trim(),
      latitude: lat,
      longitude: lng,
    );
  }
}

const Set<String> _kSeedOrPlaceholderNames = {
  '', 'lokasi terdeteksi', 'lokasi belum dikonfirmasi', 'koordinat gps', 'pin manual', 'other',
  'taman kelurahan beji', 'halte stasiun pondok cina', 'simpang kukusan timur',
  'gerbang perumahan beji', 'tikungan tanah baru', 'jembatan kemiri muka', 'jl. margonda raya, depok',
};

final RegExp _kCoordPairRe = RegExp(r'[-+]?\d{1,3}\.\d+\s*,\s*[-+]?\d{1,3}\.\d+');
final RegExp _kTrailingCoordRe = RegExp(r'(?:\s*,\s*|\s+)[-+]?\d{1,3}\.\d{2,}\s*,\s*[-+]?\d{1,3}\.\d{2,}\s*$');

const List<(double, double, String, String, String, String)> _kCorridorIndex = [
  (-6.3688, 106.8209, 'Jl. Internal Area PVUI', 'Kel. Kukusan, Kec. Beji', 'Kota Depok', 'Jawa Barat'),
  (-6.3642, 106.8286, 'Jl. Prof. Dr. Nugroho Notosusanto', 'Kel. Pondok Cina, Kec. Beji', 'Kota Depok', 'Jawa Barat'),
  (-6.3618, 106.8312, 'Jl. Prof. Dr. R. Slamet Iman Santoso', 'Kel. Pondok Cina, Kec. Beji', 'Kota Depok', 'Jawa Barat'),
  (-6.3589, 106.8224, 'Jl. Juragan Sinda II', 'Kel. Kukusan, Kec. Beji', 'Kota Depok', 'Jawa Barat'),
  (-6.3704, 106.8341, 'Gang Lenckeng', 'Kel. Pondok Cina, Kec. Beji', 'Kota Depok', 'Jawa Barat'),
  (-6.3665, 106.8261, 'Jl. Prof. Dr. Sudjono D. Pusponegoro', 'Kel. Pondok Cina, Kec. Beji', 'Kota Depok', 'Jawa Barat'),
  (-6.3551, 106.8375, 'Jl. Margonda Raya', 'Kel. Pondok Cina, Kec. Beji', 'Kota Depok', 'Jawa Barat'),
  (-6.2442, 106.7591, 'Jl. Swadarma Raya No.10', 'Kel. Ulujami, Kec. Pesanggrahan', 'Kota Jakarta Selatan', 'DKI Jakarta'),
  (-6.2170, 106.7580, 'Jl. Perjuangan', 'Kel. Kebon Jeruk, Kec. Kebon Jeruk', 'Kota Jakarta Barat', 'DKI Jakarta'),
  (-6.2248, 106.8087, 'Jl. Jend. Sudirman', 'Kel. Senayan, Kec. Kebayoran Baru', 'Kota Jakarta Selatan', 'DKI Jakarta'),
  (-6.1865, 106.8235, 'Jl. M.H. Thamrin', 'Kel. Menteng, Kec. Menteng', 'Kota Jakarta Pusat', 'DKI Jakarta'),
  (-6.2250, 106.8686, 'Jl. Matraman Raya', 'Kel. Bidara Cina, Kec. Jatinegara', 'Kota Jakarta Timur', 'DKI Jakarta'),
  (-6.1586, 106.9056, 'Jl. Boulevard Raya', 'Kel. Kelapa Gading Timur, Kec. Kelapa Gading', 'Kota Jakarta Utara', 'DKI Jakarta'),
  (-6.2715, 106.7135, 'Jl. Boulevard Bintaro Jaya', 'Kel. Pondok Jaya, Kec. Pondok Aren', 'Kota Tangerang Selatan', 'Banten'),
  (-6.2383, 106.9936, 'Jl. Ahmad Yani', 'Kel. Margajaya, Kec. Bekasi Selatan', 'Kota Bekasi', 'Jawa Barat'),
  (-6.5971, 106.7981, 'Jl. Ir. H. Juanda', 'Kel. Paledang, Kec. Bogor Tengah', 'Kota Bogor', 'Jawa Barat'),
  (-6.8915, 107.6132, 'Jl. Ir. H. Djuanda', 'Kel. Dago, Kec. Coblong', 'Kota Bandung', 'Jawa Barat'),
  (-6.9897, 110.4227, 'Jl. Pandanaran', 'Kel. Pekunden, Kec. Semarang Tengah', 'Kota Semarang', 'Jawa Tengah'),
  (-7.7828, 110.3752, 'Jl. Jend. Sudirman', 'Kel. Terban, Kec. Gondokusuman', 'Kota Yogyakarta', 'Daerah Istimewa Yogyakarta'),
  (-7.2619, 112.7378, 'Jl. Tunjungan', 'Kel. Embong Kaliasin, Kec. Genteng', 'Kota Surabaya', 'Jawa Timur'),
  (-5.3886, 105.2764, 'Jl. Kimaja', 'Kel. Perumnas Way Halim, Kec. Way Halim', 'Kota Bandar Lampung', 'Lampung'),
];

bool isRawCoordOrSeedLocation(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty || _kSeedOrPlaceholderNames.contains(text.toLowerCase())) return true;
  if (_kCoordPairRe.hasMatch(text) || text.toLowerCase().startsWith('pin manual')) return true;
  if (RegExp(r'\blokasi\s+\d', caseSensitive: false).hasMatch(text) || !text.contains(',')) return true;
  return text.length < 4;
}

ResolvedGeoPlace resolveOfflineIndonesianPlace(double lat, double lng) {
  var best = _kCorridorIndex.first;
  var minD = double.infinity;
  for (final c in _kCorridorIndex) {
    final d = math.sqrt((c.$1 - lat) * (c.$1 - lat) + (c.$2 - lng) * (c.$2 - lng));
    if (d < minD) { minD = d; best = c; }
  }
  final sub = '${best.$4}, ${best.$5}, ${best.$6}';
  final fmt = '${best.$3}, $sub';
  return ResolvedGeoPlace(
    id: 'local-${lat.toStringAsFixed(4)}-${lng.toStringAsFixed(4)}',
    headline: best.$3, subtitle: sub, formatted: fmt, city: best.$5, province: best.$6,
    latitude: lat, longitude: lng,
  );
}

String normalizeDisplayLocationName(String? rawName, double lat, double lng) {
  final stripped = (rawName ?? '').trim().replaceFirst(_kTrailingCoordRe, '').trim();
  if (stripped.isNotEmpty && !isRawCoordOrSeedLocation(stripped)) return stripped;
  return resolveOfflineIndonesianPlace(lat, lng).formatted;
}

List<ResolvedGeoPlace> searchOfflineIndonesianPlaces(String query, {int limit = 6}) {
  final q = query.trim().toLowerCase();
  if (q.length < 2) return const [];
  final tokens = q.split(RegExp(r'[\s,]+')).where((t) => t.length >= 2).toList();
  final out = <ResolvedGeoPlace>[];
  for (final c in _kCorridorIndex) {
    final hay = '${c.$3} ${c.$4} ${c.$5} ${c.$6}'.toLowerCase();
    if (tokens.isNotEmpty && tokens.any(hay.contains)) {
      out.add(resolveOfflineIndonesianPlace(c.$1, c.$2));
      if (out.length >= limit) break;
    }
  }
  return out;
}

Future<ResolvedGeoPlace> resolveCoordinatesToPlace(ApiClient? api, LatLng point, {String? authorizationHeader}) async {
  if (api != null) {
    try {
      final raw = await api.reverseGeocode(lat: point.latitude, lng: point.longitude, authorizationHeader: authorizationHeader);
      final parsed = ResolvedGeoPlace.fromMap(raw, fallbackPoint: point);
      if (parsed.formatted.isNotEmpty && !isRawCoordOrSeedLocation(parsed.formatted)) return parsed;
    } on ApiHttpException catch (err) { recordHandledError('GeoReverse', err); } on Exception catch (err) { recordHandledError('GeoReverse', err); }
  }
  return resolveOfflineIndonesianPlace(point.latitude, point.longitude);
}

Future<List<ResolvedGeoPlace>> searchVerifiedLocations(ApiClient? api, String query, {String? authorizationHeader, int limit = 6}) async {
  final clean = query.trim();
  if (clean.length < 2) return const [];
  if (api != null) {
    try {
      final rows = await api.searchGeoLocations(query: clean, limit: limit, authorizationHeader: authorizationHeader);
      final parsed = rows.map(ResolvedGeoPlace.fromMap).where((p) => p.formatted.isNotEmpty && !isRawCoordOrSeedLocation(p.formatted)).toList();
      if (parsed.isNotEmpty) return parsed;
    } on ApiHttpException catch (err) { recordHandledError('GeoSearch', err); } on Exception catch (err) { recordHandledError('GeoSearch', err); }
  }
  return searchOfflineIndonesianPlaces(clean, limit: limit);
}
