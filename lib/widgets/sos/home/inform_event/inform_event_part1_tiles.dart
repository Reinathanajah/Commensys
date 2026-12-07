import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';

class InformCategoryTile extends StatelessWidget {
  final Key? tileKey;
  final double? width;
  final String label;
  final IconData icon;
  final bool selected, emergency, centerContent;
  final VoidCallback? onTap;

  const InformCategoryTile({
    super.key, this.tileKey, this.width, required this.label, required this.icon,
    required this.selected, required this.emergency, this.centerContent = false, required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeBg = emergency ? AppTokens.p1Fill : AppTokens.navyCanvasMid;
    final dur = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? Duration.zero : const Duration(milliseconds: 160);
    final box = AnimatedContainer(
      duration: dur,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected ? activeBg : AppTokens.surfaceIceTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: selected ? activeBg : AppTokens.controlBorder, width: 1.5),
        boxShadow: selected
            ? const [BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 2.5), blurRadius: 0)]
            : const [],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: tileKey ?? Key('inform_cat_$label'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisAlignment: centerContent ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: selected ? Colors.white : AppTokens.navyCanvasMid),
                const SizedBox(width: 8),
                if (centerContent)
                  Flexible(
                    child: Text(
                      label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Arial', fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppTokens.navyCanvasTop),
                    ),
                  )
                else
                  Expanded(
                    child: Text(
                      label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Arial', fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppTokens.navyCanvasTop),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return width != null ? SizedBox(width: width, child: box) : box;
  }
}

class InformPriorityOptionChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final Color fillColor;
  final VoidCallback onTap;

  const InformPriorityOptionChip({
    super.key, required this.label, this.icon, required this.selected,
    required this.fillColor, required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dur = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? Duration.zero : const Duration(milliseconds: 160);
    return AnimatedContainer(
      duration: dur,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected ? fillColor : AppTokens.surfaceIceTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: selected ? fillColor : AppTokens.controlBorder, width: 1.5),
        boxShadow: selected
            ? const [BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 2.5), blurRadius: 0)]
            : const [],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 17, color: selected ? Colors.white : fillColor),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    label, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: 'Arial', fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppTokens.navyCanvasTop),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
