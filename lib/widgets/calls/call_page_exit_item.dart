import 'package:flutter/material.dart';

import 'call_scope.dart';

enum CallExitDirection { left, right, down, fadeOnly }

/// Reusable page-element exit choreography when an incoming or outgoing call takes over the stage.
class CallPageExitItem extends StatelessWidget {
  final CallExitDirection direction;
  final int order;
  final Widget child;

  const CallPageExitItem({
    super.key,
    required this.direction,
    this.order = 0,
    required this.child,
  });

  Offset _exitOffset() => switch (direction) {
    CallExitDirection.left => const Offset(-0.28, 0),
    CallExitDirection.right => const Offset(0.28, 0),
    CallExitDirection.down => const Offset(0, 0.35),
    CallExitDirection.fadeOnly => Offset.zero,
  };

  @override
  Widget build(BuildContext context) {
    final calls = CallScope.maybeOf(context);
    final exiting = calls?.isFullScreenOverlayVisible ?? false;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final staggerMs = (order.clamp(0, 4) * 28);
    final dur = disableAnim ? Duration.zero : Duration(milliseconds: 240 + staggerMs);

    return IgnorePointer(
      ignoring: exiting,
      child: AnimatedSlide(
        offset: exiting ? _exitOffset() : Offset.zero,
        duration: dur,
        curve: exiting ? Curves.easeInCubic : Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: exiting ? 0.0 : 1.0,
          duration: dur,
          curve: exiting ? Curves.easeInCubic : Curves.easeOutCubic,
          child: child,
        ),
      ),
    );
  }
}
