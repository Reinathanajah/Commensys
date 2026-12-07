import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import '../profile/profile_motion.dart';

/// Vertical Account/Settings action column & solid navy collapse chevron tab.
class HudProfileActions extends StatelessWidget {
  final bool isSidebarOpen;
  final VoidCallback onAccountTap;
  final VoidCallback onSettingsTap;
  final VoidCallback onToggleSidebar;

  const HudProfileActions({
    super.key,
    required this.isSidebarOpen,
    required this.onAccountTap,
    required this.onSettingsTap,
    required this.onToggleSidebar,
  });

  Widget _solidButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    required Color bg,
  }) {
    return Tooltip(
      message: tooltip,
      child: ProfilePressFeedback(
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(width: 34, height: 34, child: Icon(icon, size: 18, color: Colors.white)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabRadius = BorderRadius.only(
      topLeft: isSidebarOpen ? Radius.zero : const Radius.circular(14),
      bottomLeft: isSidebarOpen ? Radius.zero : const Radius.circular(14),
      topRight: const Radius.circular(14),
      bottomRight: const Radius.circular(14),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isSidebarOpen)
          Container(
            width: 48,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(
                top: BorderSide(color: AppTokens.cardBorderSoft, width: 1.2),
                bottom: BorderSide(color: AppTokens.cardBorderSoft, width: 1.2),
                right: BorderSide(color: AppTokens.badgeIceTint, width: 1.0),
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _solidButton(icon: Icons.person_rounded, tooltip: 'Akun', onPressed: onAccountTap, bg: AppTokens.royalBlueAccent),
                _solidButton(icon: Icons.settings_rounded, tooltip: 'Pengaturan', onPressed: onSettingsTap, bg: AppTokens.navyCanvasMid),
              ],
            ),
          ),
        Container(
          width: 32,
          decoration: BoxDecoration(
            borderRadius: tabRadius,
            boxShadow: const [BoxShadow(color: Color(0x280A1938), blurRadius: 8, offset: Offset(0, 3))],
          ),
          child: Material(
            color: AppTokens.navyCanvasMid,
            borderRadius: tabRadius,
            child: InkWell(
              onTap: onToggleSidebar,
              borderRadius: tabRadius,
              child: Center(
                child: AnimatedRotation(
                  turns: isSidebarOpen ? 0.0 : 0.5,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: const Icon(Icons.chevron_left, size: 20, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
