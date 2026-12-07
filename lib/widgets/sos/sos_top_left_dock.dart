import 'package:flutter/material.dart';

import '../hud/hud_functional_outerbox.dart';
import '../hud/hud_profile_actions.dart';

/// Commensys Light Civic Top-Left Floating Dock facade.
class SosTopLeftDock extends StatelessWidget {
  final bool isSidebarOpen;
  final String reporterMode; // 'sos' | 'form' | 'community'
  final int gpsAccuracy;
  final String displayName;
  final String locationLabel;
  final int? onlineCount;
  final VoidCallback onToggleSidebar;
  final ValueChanged<String> onModeChanged;
  final VoidCallback onAccuracyTap;
  final VoidCallback onAccountTap;
  final VoidCallback onSettingsTap;

  const SosTopLeftDock({
    super.key,
    required this.isSidebarOpen,
    required this.reporterMode,
    required this.gpsAccuracy,
    this.displayName = 'Warga Siaga',
    this.locationLabel = 'Lokasi belum dikonfirmasi',
    this.onlineCount,
    required this.onToggleSidebar,
    required this.onModeChanged,
    required this.onAccuracyTap,
    required this.onAccountTap,
    required this.onSettingsTap,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isSidebarOpen)
            HudFunctionalOuterbox(
              displayName: displayName,
              locationLabel: locationLabel,
              gpsAccuracy: gpsAccuracy,
              reporterMode: reporterMode,
              onlineCount: onlineCount,
              onModeChanged: onModeChanged,
              onAccuracyTap: onAccuracyTap,
            ),
          HudProfileActions(
            isSidebarOpen: isSidebarOpen,
            onAccountTap: onAccountTap,
            onSettingsTap: onSettingsTap,
            onToggleSidebar: onToggleSidebar,
          ),
        ],
      ),
    );
  }
}
