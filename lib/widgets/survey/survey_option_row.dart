import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Vertical 7.jpeg milestone spine + 8.jpeg full-width interactive option row with 4.jpeg tactile lip.
class SurveyOptionRow extends StatefulWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  const SurveyOptionRow({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    this.isFirst = false,
    this.isLast = false,
    required this.onTap,
  });

  @override
  State<SurveyOptionRow> createState() => _SurveyOptionRowState();
}

class _SurveyOptionRowState extends State<SurveyOptionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final dur = reducedMotion ? Duration.zero : const Duration(milliseconds: 170);
    final nodeColor = sel ? Colors.white : (_hovered ? const Color(0xCCFFFFFF) : const Color(0x88FFFFFF));
    final bgColor = sel ? const Color(0x28FFFFFF) : (_hovered ? const Color(0x14FFFFFF) : Colors.transparent);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 22,
              child: Column(
                children: [
                  Expanded(child: Container(width: 2, color: widget.isFirst ? Colors.transparent : const Color(0x4DFFFFFF))),
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: AnimatedScale(
                      scale: sel ? 1.0 : 0.72,
                      duration: dur,
                      curve: Curves.easeOutCubic,
                      child: AnimatedContainer(
                        duration: dur,
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: sel ? Colors.white : Colors.transparent,
                          border: Border.all(color: nodeColor, width: 2.2),
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: Container(width: 2, color: widget.isLast ? Colors.transparent : const Color(0x4DFFFFFF))),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: AnimatedContainer(
                  duration: dur,
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(10)),
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: widget.onTap,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 46),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.label,
                                style: TextStyle(
                                  fontFamily: 'Arial',
                                  fontFamilyFallback: AppTokens.fontStack,
                                  fontSize: 13.5,
                                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                                  height: 1.25,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Icon(widget.icon, size: 20, color: sel ? Colors.white : const Color(0xFFE2E8F0)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
