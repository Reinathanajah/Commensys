import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Tactile segmented mode selector (`SOS` overview | `Laporan` | `Warga`).
class HudModeSwitcher extends StatelessWidget {
  final String reporterMode;
  final int? onlineCount;
  final ValueChanged<String> onModeChanged;

  const HudModeSwitcher({
    super.key,
    required this.reporterMode,
    required this.onModeChanged,
    this.onlineCount,
  });

  Widget _crater(
    BuildContext context, {
    required String mode,
    required IconData icon,
    required String label,
    required Color activeColor,
  }) {
    final isActive = reporterMode == mode;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        label: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => onModeChanged(mode),
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: AnimatedContainer(
                duration: disableAnim ? Duration.zero : const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
                decoration: BoxDecoration(
                  color: isActive ? activeColor : const Color(0xFFFFFFFF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: isActive ? activeColor : AppTokens.controlBorder, width: isActive ? 1.6 : 1.2),
                  boxShadow: isActive
                      ? const [BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 2), blurRadius: 0)]
                      : const [],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 16, color: isActive ? Colors.white : AppTokens.navyCanvasTop),
                    const SizedBox(height: 1),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: isActive ? Colors.white : AppTokens.navyCanvasTop),
                    ),
                    const SizedBox(height: 2),
                    Container(
                      width: 16,
                      height: 2,
                      decoration: BoxDecoration(
                        color: isActive ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTokens.surfaceIceTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTokens.controlBorder),
      ),
      child: Row(
        children: [
          _crater(context, mode: 'sos', icon: Icons.dashboard_rounded, label: 'SOS', activeColor: AppTokens.p1Fill),
          const SizedBox(width: 4),
          _crater(context, mode: 'form', icon: Icons.description_rounded, label: 'Laporan', activeColor: AppTokens.royalBlueAccent),
          const SizedBox(width: 4),
          _crater(
            context,
            mode: 'community',
            icon: Icons.groups_rounded,
            label: onlineCount != null ? 'Warga ($onlineCount)' : 'Warga',
            activeColor: const Color(0xFF15803D),
          ),
        ],
      ),
    );
  }
}
