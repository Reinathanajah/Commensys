import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Domino Wave Text animation matching demo CSS `@keyframes domino-wave`
class DominoWaveText extends StatefulWidget {
  final String text;
  final TextStyle? style;

  const DominoWaveText({super.key, required this.text, this.style});

  @override
  State<DominoWaveText> createState() => _DominoWaveTextState();
}

class _DominoWaveTextState extends State<DominoWaveText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disable) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final defaultStyle = widget.style ??
        const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 2.0);
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return Text(widget.text, textAlign: TextAlign.center, style: defaultStyle);
    }
    final chars = widget.text.split('');
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          return Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: List.generate(chars.length, (idx) {
              final ch = chars[idx];
              if (ch == ' ') return const SizedBox(width: 6);
              final phase = (t - (idx * 0.035)) % 1.0;
              final wave = math.sin(phase * 2 * math.pi);
              final offsetY = wave > 0 ? -wave * 4.0 : 0.0;
              final glowAlpha = wave > 0 ? (wave * 0.9).clamp(0.0, 1.0) : 0.0;
              final opacity = (0.85 + (wave > 0 ? wave * 0.15 : 0.0)).clamp(0.0, 1.0);
              return Transform.translate(
                offset: Offset(0, offsetY),
                child: Opacity(
                  opacity: opacity,
                  child: Text(
                    ch,
                    style: defaultStyle.copyWith(
                      shadows: glowAlpha > 0.1
                          ? [Shadow(color: Colors.white.withValues(alpha: glowAlpha), blurRadius: 8 * glowAlpha)]
                          : null,
                    ),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}
