import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Header 2-step connected node rail (7.jpeg) and docked continuous progress fill bar (8.jpeg).
class SurveyTimelineHeader extends StatelessWidget {
  final int step;

  const SurveyTimelineHeader({super.key, required this.step});

  @override
  Widget build(BuildContext context) {
    final stepTwo = step >= 1;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _node(active: true, done: stepTwo),
        AnimatedContainer(
          duration: const Duration(milliseconds: 280),
          width: 24,
          height: 2.5,
          color: stepTwo ? AppTokens.royalBlueAccent : AppTokens.cardBorderSoft,
        ),
        _node(active: stepTwo, done: false),
      ],
    );
  }

  Widget _node({required bool active, required bool done}) {
    final filled = active || done;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? AppTokens.royalBlueAccent : AppTokens.bgSubtle,
        border: Border.all(color: filled ? AppTokens.royalBlueAccent : AppTokens.borderCard, width: 1.5),
      ),
      child: done ? const Icon(Icons.check_rounded, size: 12, color: Colors.white) : null,
    );
  }
}

class SurveyBottomProgressBar extends StatelessWidget {
  final double fraction;

  const SurveyBottomProgressBar({super.key, required this.fraction});

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 4,
        width: double.infinity,
        child: DecoratedBox(
          decoration: const BoxDecoration(color: Color(0x33FFFFFF)),
          child: Align(
            alignment: Alignment.centerLeft,
            child: AnimatedFractionallySizedBox(
              duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 340),
              curve: Curves.easeOutCubic,
              widthFactor: fraction.clamp(0.0, 1.0),
              child: const SizedBox.expand(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
