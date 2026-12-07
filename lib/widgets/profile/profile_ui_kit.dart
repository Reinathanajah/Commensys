import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Pure white solid borderless icon tile matching DESIGN.md visual direction.
class ProfileSolidIconBadge extends StatelessWidget {
  final IconData icon;
  final Color tileColor;
  final double size, iconSize;
  final bool circle;

  const ProfileSolidIconBadge({
    super.key, required this.icon, this.tileColor = AppTokens.royalBlueAccent,
    this.size = 36, this.iconSize = 18, this.circle = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size, height: size, alignment: Alignment.center,
      decoration: BoxDecoration(color: tileColor, shape: circle ? BoxShape.circle : BoxShape.rectangle, borderRadius: circle ? null : BorderRadius.circular(10)),
      child: Icon(icon, size: iconSize, color: Colors.white),
    );
  }
}

/// Structured white card (`5.jpeg` clean card rhythm + `4.jpeg` tactile bottom lip).
class ProfileStructuredCard extends StatelessWidget {
  final String? title;
  final IconData? headerIcon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const ProfileStructuredCard({super.key, this.title, this.headerIcon, this.trailing, required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.cardBorderSoft, width: 1.25),
        boxShadow: const [
          BoxShadow(color: Color(0xFF0E295E), blurRadius: 0, offset: Offset(0, 3)),
          BoxShadow(color: Color(0x1C0A1938), blurRadius: 16, offset: Offset(0, 6)),
        ],
      ),
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null || trailing != null) ...[
              Row(
                children: [
                  if (headerIcon != null) ...[
                    ProfileSolidIconBadge(icon: headerIcon!, tileColor: AppTokens.navyCanvasMid, size: 30, iconSize: 16),
                    const SizedBox(width: 10),
                  ],
                  if (title != null)
                    Expanded(child: Text(title!, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 15, fontWeight: FontWeight.w800))),
                  if (trailing != null) trailing!,
                ],
              ),
              const SizedBox(height: 10),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

/// Hairline-separated row (`5.jpeg` Personal/Account info pattern) on pure white surface.
class ProfileInfoRow extends StatelessWidget {
  final IconData icon;
  final String label, value;
  final Widget? valueWidget;
  final bool showDivider, isMono, compact;
  final Color badgeColor;

  const ProfileInfoRow({
    super.key, required this.icon, required this.label, required this.value, this.valueWidget,
    this.showDivider = true, this.isMono = false, this.compact = false, this.badgeColor = AppTokens.royalBlueAccent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: compact ? 7.5 : 10),
      decoration: showDivider ? const BoxDecoration(border: Border(bottom: BorderSide(color: AppTokens.badgeIceTint, width: 1))) : null,
      child: Row(
        crossAxisAlignment: valueWidget != null ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          Padding(
            padding: EdgeInsets.only(top: valueWidget != null ? 2 : 0),
            child: SizedBox(
              width: compact ? 24 : 28,
              child: Icon(icon, size: compact ? 19 : 22, color: badgeColor),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                valueWidget ?? Text(value, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: isMono ? 'monospace' : 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13.5, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Borderless high-contrast action button (`>= 44 px` touch target) with pure white filled icon.
class ProfileSolidActionPill extends StatelessWidget {
  final Key? buttonKey;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color backgroundColor;

  const ProfileSolidActionPill({super.key, this.buttonKey, required this.icon, required this.label, required this.onPressed, this.backgroundColor = AppTokens.royalBlueAccent});

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      key: buttonKey, onPressed: onPressed,
      icon: Icon(icon, color: Colors.white, size: 17),
      label: Text(label, style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
      style: FilledButton.styleFrom(
        backgroundColor: backgroundColor, foregroundColor: Colors.white,
        minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)), elevation: 0,
      ),
    );
  }
}
