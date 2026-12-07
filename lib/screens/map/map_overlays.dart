import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../../services/live_location_controller.dart';
import '../../services/location_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/map/osm_map.dart';
List<UserPresencePin> buildMapUserPins(
  LiveLocationController? live,
  LatLng? localPoint,
) {
  if (live == null) return const [];
  final serverPins = live.activeUsers;
  final hasSelfOnServer = serverPins.any((p) => p.isSelf);
  final session = live.authSession.currentSession;
  final selfPoint = live.currentPoint ?? localPoint;
  if (hasSelfOnServer || selfPoint == null || session == null) {
    return serverPins;
  }
  return [
    UserPresencePin(
      userId: session.userId,
      username: session.username,
      displayName: session.displayName,
      role: session.role,
      point: selfPoint,
      accuracyM: live.accuracyM,
      locationSource: live.locationSource,
      isOnline: true,
      isSelf: true,
      locationPrecision: 'exact',
    ),
    ...serverPins,
  ];
}
List<Widget> buildMapOverlays({
  required BuildContext context,
  required bool blocked,
  required bool loading,
  required LocationAccess? access,
  required String? error,
  required bool tileFailed,
  required VoidCallback onOpenSettings,
  required VoidCallback onActivateLocation,
}) {
  return [
    if (blocked && !loading)
      Positioned(
        top: (error != null || tileFailed) ? 54 : 10,
        left: 10,
        right: 10,
        child: Material(
          color: Colors.white.withValues(alpha: 0.96),
          elevation: 2,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTokens.cardBorderSoft, width: 1.2),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(color: AppTokens.surfaceIceTint, borderRadius: BorderRadius.circular(8)),
                      child: const Icon(Icons.location_off_outlined, size: 17, color: AppTokens.royalBlueAccent),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            access == LocationAccess.serviceDisabled ? 'Aktifkan layanan lokasi' : 'Aktifkan izin lokasi',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12.5, fontWeight: FontWeight.w800),
                          ),
                          const Text(
                            'Peta dibuka pada wilayah Depok, bukan lokasi Anda.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 10.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTokens.royalBlueAccent,
                      foregroundColor: Colors.white,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      minimumSize: const Size(0, 32),
                    ),
                    onPressed: access == LocationAccess.deniedForever || access == LocationAccess.serviceDisabled ? onOpenSettings : onActivateLocation,
                    child: Text(
                      access == LocationAccess.serviceDisabled
                          ? 'Buka Settings lokasi'
                          : access == LocationAccess.deniedForever ? 'Buka Settings aplikasi' : 'Aktifkan lokasi',
                      style: const TextStyle(fontFamily: 'Arial', fontSize: 11.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    if (loading) const Align(alignment: Alignment.topCenter, child: LinearProgressIndicator(color: AppTokens.royalBlueAccent)),
    if (error != null || tileFailed)
      Positioned(
        top: loading ? 8 : 10,
        left: 10,
        right: 10,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFFECACA), width: 1.3),
            boxShadow: const [BoxShadow(color: AppTokens.p1Text, offset: Offset(0, 2))],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (error != null) Text(error, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.p1Text, fontSize: 12, fontWeight: FontWeight.w700)),
              if (tileFailed) const Text('Sebagian peta gagal dimuat. Periksa koneksi internet.', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    const OsmAttribution(),
  ];
}
