import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

class EmergencyCategorySpec {
  final String id;
  final String short;
  final String asset;
  final IconData icon;
  final Color accent;
  final Color tint;

  const EmergencyCategorySpec({
    required this.id,
    required this.short,
    required this.asset,
    required this.icon,
    required this.accent,
    required this.tint,
  });
}

const List<EmergencyCategorySpec> kEmergencyCategories = [
  EmergencyCategorySpec(
    id: 'Medis',
    short: 'Medis',
    asset: 'assets/images/Komponen_Medis_crop.png',
    icon: Icons.medical_services_rounded,
    accent: Color(0xFFDC2626),
    tint: Color(0xFFFEF2F2),
  ),
  EmergencyCategorySpec(
    id: 'Kebakaran',
    short: 'Api',
    asset: 'assets/images/Komponen_Kebakaran_crop.png',
    icon: Icons.local_fire_department_rounded,
    accent: Color(0xFFEA580C),
    tint: Color(0xFFFFF7ED),
  ),
  EmergencyCategorySpec(
    id: 'Keamanan',
    short: 'Aman',
    asset: 'assets/images/Komponen_Security_crop.png',
    icon: Icons.shield_rounded,
    accent: Color(0xFF1D4ED8),
    tint: Color(0xFFEFF6FF),
  ),
  EmergencyCategorySpec(
    id: 'Kecelakaan',
    short: 'Laka',
    asset: 'assets/images/Komponen_Kecelakaan_crop.png',
    icon: Icons.car_crash_rounded,
    accent: Color(0xFFB45309),
    tint: Color(0xFFFFFBEB),
  ),
];

class QuickCategoryChip extends StatelessWidget {
  final EmergencyCategorySpec spec;
  final bool isSelected;
  final VoidCallback onTap;

  const QuickCategoryChip({
    super.key,
    required this.spec,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2.5),
        child: Tooltip(
          message: spec.id,
          child: Semantics(
            button: true,
            selected: isSelected,
            label: spec.id,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: AnimatedContainer(
                  duration: disableAnim ? Duration.zero : const Duration(milliseconds: 160),
                  height: 46,
                  decoration: BoxDecoration(
                    color: isSelected ? spec.accent : const Color(0xFFFFFFFF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected ? spec.accent : AppTokens.controlBorder,
                      width: 1.5,
                    ),
                    boxShadow: const [
                      BoxShadow(color: Color(0x140F172A), blurRadius: 3, offset: Offset(0, 2)),
                    ],
                  ),
                  child: Center(
                  child: Container(
                    width: 30,
                    height: 30,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: isSelected ? Colors.white : spec.tint,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Image.asset(
                      spec.asset,
                      width: 22,
                      height: 22,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) =>
                          Icon(spec.icon, size: 19, color: spec.accent),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}
