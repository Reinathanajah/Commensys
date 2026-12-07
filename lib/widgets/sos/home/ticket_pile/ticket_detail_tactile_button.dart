import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';

/// Pure white borderless textured action tile matching Edit Profile `Minat` pills.
class TicketDetailTactileButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool isBusy;
  final bool enabled;

  const TicketDetailTactileButton({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.isBusy = false,
    this.enabled = true,
  });

  @override
  State<TicketDetailTactileButton> createState() => _TicketDetailTactileButtonState();
}

class _TicketDetailTactileButtonState extends State<TicketDetailTactileButton> {
  bool _hovered = false, _pressed = false, _focused = false;

  Color _resolveBg(bool active) {
    if (!active) return const Color(0xFFF1F5F9);
    return (_hovered && !_pressed) ? const Color(0xFFF8FAFC) : Colors.white;
  }

  List<BoxShadow> _buildShadows(bool active) {
    if (!active) {
      return const [BoxShadow(color: Color(0xFFE2E8F0), offset: Offset(0, 1.5), blurRadius: 0)];
    }
    return [
      BoxShadow(color: const Color(0xFFCBD5E1), offset: Offset(0, _pressed ? 1.0 : 2.5), blurRadius: 0),
      BoxShadow(color: _hovered ? const Color(0x280E295E) : const Color(0x1A0E295E), offset: const Offset(0, 6), blurRadius: 12),
    ];
  }

  Widget _buildSurface({required bool active, required Duration dur}) {
    final fg = active ? AppTokens.royalBlueAccent : const Color(0xFF94A3B8);
    return Opacity(
      opacity: active ? 1.0 : 0.48,
      child: AnimatedContainer(
        duration: dur,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, (active && _pressed) ? 1.5 : 0, 0),
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: _resolveBg(active),
          borderRadius: BorderRadius.circular(12),
          border: (active && _focused) ? Border.all(color: AppTokens.royalBlueAccent, width: 1.5) : null,
          boxShadow: _buildShadows(active),
        ),
        child: Row(
          children: [
            Icon(widget.icon, size: 19, color: fg),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontFamilyFallback: const ['Plus Jakarta Sans', 'Arial', 'sans-serif'],
                  color: fg,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.15,
                ),
              ),
            ),
            if (active && widget.isBusy)
              const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.royalBlueAccent)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.enabled && widget.onTap != null;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final dur = disableAnim ? Duration.zero : const Duration(milliseconds: 120);
    final tappable = active && !widget.isBusy;

    return FocusableActionDetector(
      enabled: active,
      mouseCursor: active ? SystemMouseCursors.click : SystemMouseCursors.forbidden,
      onShowHoverHighlight: (v) { if (mounted) setState(() => _hovered = active && v); },
      onShowFocusHighlight: (v) { if (mounted) setState(() => _focused = active && v); },
      child: GestureDetector(
        onTapDown: active ? (_) => setState(() => _pressed = true) : null,
        onTapUp: active ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: () { if (_pressed) setState(() => _pressed = false); },
        onTap: tappable ? widget.onTap : null,
        child: Semantics(
          button: true,
          enabled: tappable,
          label: active ? widget.label : '${widget.label} diblokir',
          child: _buildSurface(active: active, dur: dur),
        ),
      ),
    );
  }
}
