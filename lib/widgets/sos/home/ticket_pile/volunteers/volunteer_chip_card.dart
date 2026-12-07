import 'package:flutter/material.dart';

import '../../../../../services/calls/call_models.dart';
import '../../../../../theme/app_tokens.dart';
import '../../../../profile/commensys_avatar.dart';

/// Borderless white 3D-beveled participant card showing left avatar & bold Arial 12-char name.
class VolunteerChipCard extends StatefulWidget {
  final EventVolunteerParticipant volunteer;
  final VoidCallback onTap;

  const VolunteerChipCard({super.key, required this.volunteer, required this.onTap});

  @override
  State<VolunteerChipCard> createState() => _VolunteerChipCardState();
}

class _VolunteerChipCardState extends State<VolunteerChipCard> {
  bool _pressed = false, _hovered = false, _focused = false;

  @override
  Widget build(BuildContext context) {
    final label = formatVolunteerChipName(widget.volunteer.displayName);
    final bg = (_hovered || _focused) ? AppTokens.surfaceIceTint : Colors.white;
    return Semantics(
      button: true,
      label: widget.volunteer.displayName,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        child: GestureDetector(
          key: Key('volunteer_chip_${widget.volunteer.userId}'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            transform: Matrix4.translationValues(0, _pressed ? 2.0 : 0.0, 0),
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              boxShadow: _pressed
                  ? const [
                      BoxShadow(color: Color(0xFFD5E0EE), offset: Offset(0, 1), blurRadius: 0),
                      BoxShadow(color: Color(0x140A1938), offset: Offset(0, 2), blurRadius: 4),
                    ]
                  : const [
                      BoxShadow(color: Color(0xFFD5E0EE), offset: Offset(0, 3), blurRadius: 0),
                      BoxShadow(color: Color(0x180A1938), offset: Offset(0, 5), blurRadius: 10),
                    ],
            ),
            child: Row(
              children: [
                CommensysAvatar(
                  avatarData: widget.volunteer.avatarData,
                  identityKey: widget.volunteer.userId,
                  avatarColorHex: widget.volunteer.avatarColor,
                  size: 28,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(
                          fontFamily: 'Arial',
                          color: AppTokens.navyCanvasTop,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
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
