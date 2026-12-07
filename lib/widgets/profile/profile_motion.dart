import 'package:flutter/material.dart';

/// Kalceria genie easing (`cubic-bezier(0.19, 1, 0.22, 1)`) for Profile dialogs & accordions.
const Curve kProfileGenieCurve = Cubic(0.19, 1.0, 0.22, 1.0);
const Duration kProfileGenieDuration = Duration(milliseconds: 280);

/// Genie pop-in/out transition (scale + slide + fade), bypassed on reduced motion.
Widget buildProfileGenieTransition(
  BuildContext context,
  Animation<double> animation,
  Widget child, {
  double beginScale = 0.84,
  double beginOffsetY = 0.06,
}) {
  if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
  final curved = CurvedAnimation(parent: animation, curve: kProfileGenieCurve, reverseCurve: Curves.easeInCubic);
  return FadeTransition(
    opacity: curved,
    child: SlideTransition(
      position: Tween<Offset>(begin: Offset(0, beginOffsetY), end: Offset.zero).animate(curved),
      child: ScaleTransition(scale: Tween<double>(begin: beginScale, end: 1.0).animate(curved), child: child),
    ),
  );
}

/// Launches a dialog with deep-navy atmospheric scrim and graceful genie entrance/exit.
Future<T?> showProfileGenieDialog<T>(
  BuildContext context, {
  required String barrierLabel,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  double beginScale = 0.84,
  Color barrierColor = const Color(0xB30A1938),
}) {
  final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: barrierColor,
    transitionDuration: disable ? Duration.zero : kProfileGenieDuration,
    pageBuilder: (ctx, _, __) => builder(ctx),
    transitionBuilder: (ctx, anim, _, child) => buildProfileGenieTransition(ctx, anim, child, beginScale: beginScale),
  );
}

/// Staggered genie card entrance driven by a single AnimationController (no raw Timers).
class ProfileGenieReveal extends StatefulWidget {
  final Widget child;
  final int order;

  const ProfileGenieReveal({super.key, required this.child, this.order = 0});

  @override
  State<ProfileGenieReveal> createState() => _ProfileGenieRevealState();
}

class _ProfileGenieRevealState extends State<ProfileGenieReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 340));
    final start = (widget.order.clamp(0, 5) * 0.08).clamp(0.0, 0.45);
    _anim = CurvedAnimation(parent: _ctrl, curve: Interval(start, 1.0, curve: kProfileGenieCurve));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) { _ctrl.value = 1.0; _started = true; }
    else if (!_started) { _started = true; _ctrl.forward(); }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => buildProfileGenieTransition(context, _anim, widget.child, beginScale: 0.94, beginOffsetY: 0.05);
}

/// Gentle press scale spring (`1.0 -> 0.96`) for interactive Profile buttons & icons.
class ProfilePressFeedback extends StatefulWidget {
  final Widget child;
  final bool enabled;

  const ProfilePressFeedback({super.key, required this.child, this.enabled = true});

  @override
  State<ProfilePressFeedback> createState() => _ProfilePressFeedbackState();
}

class _ProfilePressFeedbackState extends State<ProfilePressFeedback> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final disable = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) || !widget.enabled;
    return AnimatedScale(
      scale: (!disable && _pressed) ? 0.96 : 1.0,
      duration: disable ? Duration.zero : const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: Listener(
        onPointerDown: disable ? null : (_) => setState(() => _pressed = true),
        onPointerUp: disable ? null : (_) => setState(() => _pressed = false),
        onPointerCancel: disable ? null : (_) => setState(() => _pressed = false),
        child: widget.child,
      ),
    );
  }
}
