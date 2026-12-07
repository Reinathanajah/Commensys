import 'package:flutter/material.dart';

import 'overlays/sos_button_disc.dart';

/// Commensys 2D Light Civic Tactile SOS Trigger Button.
class SosButton extends StatefulWidget {
  final VoidCallback onTrigger;
  final double size;

  const SosButton({
    super.key,
    required this.onTrigger,
    this.size = 108.0,
  });

  @override
  State<SosButton> createState() => _SosButtonState();
}

class _SosButtonState extends State<SosButton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;
  bool _isPressed = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _pulseAnimation = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeOutQuad,
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return RepaintBoundary(
      child: Semantics(
        button: true,
        label: 'Kirim sinyal darurat SOS',
        child: AnimatedBuilder(
          animation: _pulseAnimation,
          builder: (context, child) {
            final progress = disableAnim ? 0.0 : _pulseAnimation.value;
            final rippleScale = 1.0 + (progress * 0.24);
            final rippleOpacity = disableAnim ? 0.0 : (1.0 - progress).clamp(0.0, 1.0) * 0.45;
            return SizedBox(
              width: widget.size,
              height: widget.size,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  IgnorePointer(
                    child: Container(
                      width: widget.size * rippleScale,
                      height: widget.size * rippleScale,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFDC2626).withValues(alpha: rippleOpacity), width: 2.0),
                      ),
                    ),
                  ),
                  child!,
                ],
              ),
            );
          },
          child: GestureDetector(
            onTapDown: (_) {
              setState(() => _isPressed = true);
              if (!disableAnim) _pulseController.forward(from: 0.0);
            },
            onTapUp: (_) {
              setState(() => _isPressed = false);
              widget.onTrigger();
            },
            onTapCancel: () => setState(() => _isPressed = false),
            child: AnimatedScale(
              scale: (_isPressed && !disableAnim) ? 0.94 : 1.0,
              duration: disableAnim ? Duration.zero : const Duration(milliseconds: 110),
              curve: Curves.easeOutCubic,
              child: SosButtonDisc(size: widget.size),
            ),
          ),
        ),
      ),
    );
  }
}
