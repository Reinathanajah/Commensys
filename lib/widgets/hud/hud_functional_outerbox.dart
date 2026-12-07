import 'package:flutter/material.dart';

import 'hud_mode_switcher.dart';

/// Solid Light Civic HUD Info & Mode Outerbox card for Commensys.
class HudFunctionalOuterbox extends StatelessWidget {
  final String displayName;
  final String locationLabel;
  final int gpsAccuracy;
  final String reporterMode;
  final int? onlineCount;
  final ValueChanged<String> onModeChanged;
  final VoidCallback onAccuracyTap;

  const HudFunctionalOuterbox({
    super.key,
    required this.displayName,
    required this.locationLabel,
    required this.gpsAccuracy,
    required this.reporterMode,
    required this.onModeChanged,
    required this.onAccuracyTap,
    this.onlineCount,
  });

  @override
  Widget build(BuildContext context) {
    final accColor = gpsAccuracy <= 25
        ? const Color(0xFF1A7F37)
        : gpsAccuracy <= 50
            ? const Color(0xFFB45309)
            : const Color(0xFFDC2626);

    final screenW = MediaQuery.maybeSizeOf(context)?.width;
    final boxWidth = screenW != null ? (screenW - 120).clamp(176.0, 224.0) : 224.0;
    return Container(
      width: boxWidth,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          bottomLeft: Radius.circular(16),
        ),
        border: Border.all(color: const Color(0xFFD0D7DE), width: 1.5),
        boxShadow: const [BoxShadow(color: Color(0x1F0F172A), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              children: [
                Image.asset(
                  'assets/images/Logo_Gambar_crop.png',
                  width: 22,
                  height: 22,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(Icons.shield_rounded, color: Color(0xFFDC2626), size: 20),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Hai, $displayName!',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFF1F2328), fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: -0.2),
                  ),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Divider(height: 1, thickness: 1, color: Color(0xFFE5E7EB)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              children: [
                const Icon(Icons.location_on_rounded, size: 13, color: Color(0xFF0969DA)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    locationLabel,
                    style: const TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Semantics(
                  button: true,
                  label: 'Akurasi GPS plus minus $gpsAccuracy meter',
                  child: InkWell(
                    onTap: onAccuracyTap,
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Center(
                        widthFactor: 1.0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF6F8FA),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: accColor),
                          ),
                          child: Text(
                            '±${gpsAccuracy}m',
                            style: TextStyle(color: accColor, fontSize: 10.5, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: HudModeSwitcher(
              reporterMode: reporterMode,
              onlineCount: onlineCount,
              onModeChanged: onModeChanged,
            ),
          ),
        ],
      ),
    );
  }
}
