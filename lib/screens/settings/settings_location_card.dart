import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../services/location_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/profile/profile_motion.dart';
import '../../widgets/profile/profile_ui_kit.dart';

String resolveSettingsLocationMessage(LocationAccess access) {
  return switch (access) {
    LocationAccess.ready => 'Lokasi otomatis aktif.',
    LocationAccess.denied => 'Izin lokasi ditolak.',
    LocationAccess.deniedForever => 'Izin ditolak permanen. Buka Settings aplikasi.',
    LocationAccess.serviceDisabled => 'Layanan lokasi perangkat mati. Buka Settings lokasi.',
  };
}

class SettingsLocationCard extends StatelessWidget {
  final LocationPermission? permission;
  final bool? serviceEnabled;
  final bool loading;
  final String? message;
  final VoidCallback onActivate;
  final VoidCallback onOpenSettings;

  const SettingsLocationCard({
    super.key,
    required this.permission,
    required this.serviceEnabled,
    required this.loading,
    required this.message,
    required this.onActivate,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final granted = permission == LocationPermission.whileInUse || permission == LocationPermission.always;
    final blockedPermanently = permission == LocationPermission.deniedForever;

    return ProfileStructuredCard(
      title: 'Izin Lokasi',
      headerIcon: Icons.location_on_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Izin aplikasi: ${switch (permission) {
              LocationPermission.always || LocationPermission.whileInUse => 'Diizinkan',
              LocationPermission.deniedForever => 'Ditolak permanen',
              LocationPermission.denied => 'Belum diizinkan / ditolak',
              _ => 'Tidak tersedia',
            }}',
            style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            'Layanan perangkat: ${serviceEnabled == null ? 'Tidak tersedia' : (serviceEnabled! ? 'Aktif' : 'Mati')}',
            style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          if (loading) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(color: AppTokens.royalBlueAccent, backgroundColor: AppTokens.badgeIceTint),
          ],
          if (message != null) ...[
            const SizedBox(height: 6),
            Text(message!, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasMid, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ProfilePressFeedback(
                child: ProfileSolidActionPill(
                  icon: Icons.my_location_rounded,
                  label: 'Aktifkan lokasi otomatis',
                  onPressed: loading || blockedPermanently || (granted && serviceEnabled == true) ? null : onActivate,
                  backgroundColor: AppTokens.royalBlueAccent,
                ),
              ),
              if (blockedPermanently || (granted && serviceEnabled == false))
                ProfilePressFeedback(
                  child: ProfileSolidActionPill(
                    icon: Icons.open_in_new_rounded,
                    label: blockedPermanently ? 'Buka Settings aplikasi' : 'Buka Settings lokasi',
                    onPressed: onOpenSettings,
                    backgroundColor: AppTokens.navyCanvasMid,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
