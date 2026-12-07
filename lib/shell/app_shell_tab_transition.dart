import 'package:flutter/material.dart';

import '../widgets/profile/profile_motion.dart';

/// Smoothly animates horizontal+fade entrance on AppShell tab switches without resetting [IndexedStack] state.
class AppShellTabTransition extends StatefulWidget {
  final int index;
  final Widget child;

  const AppShellTabTransition({super.key, required this.index, required this.child});

  @override
  State<AppShellTabTransition> createState() => _AppShellTabTransitionState();
}

class _AppShellTabTransitionState extends State<AppShellTabTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late Animation<double> _opacity;
  late Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: 1.0,
    );
    _bindCurves(forward: true);
  }

  void _bindCurves({required bool forward}) {
    final curved = CurvedAnimation(parent: _ctrl, curve: kProfileGenieCurve);
    _opacity = Tween<double>(begin: 0.78, end: 1.0).animate(curved);
    _slide = Tween<Offset>(
      begin: Offset(forward ? 0.04 : -0.04, 0),
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void didUpdateWidget(covariant AppShellTabTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
        _ctrl.value = 1.0;
        return;
      }
      _bindCurves(forward: widget.index >= oldWidget.index);
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}
