import 'package:animations/animations.dart';
import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import '../../widgets/auth/widgets/commensys_canvas_backdrop.dart';

/// Full-bleed deep navy-to-sea-blue shell with horizontal left-right SharedAxis transitions.
class AuthScaffoldShell extends StatelessWidget {
  final String? backgroundAsset;
  final Animation<Offset> slideAnimation;
  final Animation<double> fadeAnimation;
  final bool topAligned;
  final bool reverseTransition;
  final Widget child;

  const AuthScaffoldShell({
    super.key,
    this.backgroundAsset,
    required this.slideAnimation,
    required this.fadeAnimation,
    this.topAligned = false,
    this.reverseTransition = false,
    required this.child,
  });

  static Widget _slideBuilder(
    Widget currentChild,
    Animation<double> primaryAnimation,
    Animation<double> secondaryAnimation,
  ) {
    return SharedAxisTransition(
      animation: primaryAnimation,
      secondaryAnimation: secondaryAnimation,
      transitionType: SharedAxisTransitionType.horizontal,
      fillColor: Colors.transparent,
      child: currentChild,
    );
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Scaffold(
      backgroundColor: AppTokens.navyCanvasTop,
      body: CommensysCanvasBackdrop(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 360;
              final hPad = compact ? 14.0 : 24.0;
              final vPad = compact ? 16.0 : 24.0;
              return SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - vPad * 2).clamp(0.0, 2000.0),
                  ),
                  child: Align(
                    alignment: topAligned ? const Alignment(0, -0.34) : Alignment.center,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: SlideTransition(
                        position: slideAnimation,
                        child: FadeTransition(
                          opacity: fadeAnimation,
                          child: PageTransitionSwitcher(
                            reverse: reverseTransition,
                            duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 360),
                            transitionBuilder: _slideBuilder,
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
