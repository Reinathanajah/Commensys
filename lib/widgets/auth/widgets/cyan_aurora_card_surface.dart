import 'package:flutter/material.dart';

import 'aurora_surface_tone.dart';

export 'aurora_surface_tone.dart' show AuroraSurfaceTone;

/// Dynamic, lightweight aurora surface inspired by Kalceria / TheWeb.
/// Runs a finite settle sweep on mount or step transitions plus pointer parallax inside a RepaintBoundary.
class CyanAuroraCardSurface extends StatefulWidget {
  final String phaseKey;
  final double borderRadius;
  final Color? borderColor;
  final AuroraSurfaceTone tone;
  final Widget child;

  const CyanAuroraCardSurface({
    super.key, required this.phaseKey, this.borderRadius = 22, this.borderColor,
    this.tone = AuroraSurfaceTone.cyan, required this.child,
  });

  @override
  State<CyanAuroraCardSurface> createState() => _CyanAuroraCardSurfaceState();
}

class _CyanAuroraCardSurfaceState extends State<CyanAuroraCardSurface> with SingleTickerProviderStateMixin {
  late final AnimationController _glideCtrl;
  final ValueNotifier<Offset> _hover = ValueNotifier<Offset>(Offset.zero);
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _glideCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 950));
  }

  void _syncMotion() {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced) { _glideCtrl.value = 1.0; } else { _glideCtrl.forward(from: 0.0); }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) { _started = true; _syncMotion(); }
  }

  @override
  void didUpdateWidget(covariant CyanAuroraCardSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phaseKey != widget.phaseKey) _syncMotion();
  }

  @override
  void dispose() { _hover.dispose(); _glideCtrl.dispose(); super.dispose(); }

  void _updateHover(PointerEvent e) {
    final size = context.size;
    if (size == null || size.width <= 0 || size.height <= 0) return;
    final nx = ((e.localPosition.dx / size.width) - 0.5).clamp(-0.5, 0.5);
    final ny = ((e.localPosition.dy / size.height) - 0.5).clamp(-0.5, 0.5);
    final cur = _hover.value;
    if ((cur.dx - nx).abs() > 0.02 || (cur.dy - ny).abs() > 0.02) _hover.value = Offset(nx, ny);
  }

  static Widget _auroraOrb({
    double? top, double? bottom, double? left, double? right, required double size,
    required List<Color> colors, required List<double> stops,
  }) => Positioned(
    top: top, bottom: bottom, left: left, right: right, width: size, height: size,
    child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: colors, stops: stops))),
  );

  Widget _buildBackdrop(double t, double phaseSign, AuroraTonePalette palette) {
    final h = _hover.value;
    final driftX = (1.0 - t) * 28.0 * phaseSign + h.dx * 24.0;
    final driftY = (1.0 - t) * 18.0 - h.dy * 18.0;
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft, end: Alignment.bottomRight, stops: const [0.0, 0.44, 1.0],
                colors: palette.baseGradient,
              ),
            ),
          ),
        ),
        _auroraOrb(top: -60 - driftY, right: -48 - driftX, size: 245, colors: palette.topRightOrb, stops: const [0.0, 0.56, 1.0]),
        _auroraOrb(bottom: -68 + driftY, left: -50 + driftX, size: 265, colors: palette.bottomLeftOrb, stops: const [0.0, 0.54, 1.0]),
        _auroraOrb(top: 64 + driftY * 0.7, left: 52 + driftX * 1.1, size: 210, colors: palette.centerOrb, stops: const [0.0, 1.0]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = auroraTonePaletteFor(widget.tone);
    final innerRadius = (widget.borderRadius - 1.4).clamp(4.0, widget.borderRadius);
    final phaseSign = widget.phaseKey.hashCode.isEven ? 1.0 : -1.0;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(color: widget.borderColor ?? palette.defaultBorder, width: 1.4),
        boxShadow: const [
          BoxShadow(color: Color(0xFF0E295E), blurRadius: 0, offset: Offset(0, 4)),
          BoxShadow(color: Color(0x280A1938), blurRadius: 22, offset: Offset(0, 10)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(innerRadius),
        child: MouseRegion(
          onHover: _updateHover,
          onExit: (_) { if (_hover.value != Offset.zero) _hover.value = Offset.zero; },
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: Listenable.merge([_glideCtrl, _hover]),
                      builder: (_, __) => _buildBackdrop(Curves.easeOutCubic.transform(_glideCtrl.value), phaseSign, palette),
                    ),
                  ),
                ),
              ),
              widget.child,
            ],
          ),
        ),
      ),
    );
  }
}
