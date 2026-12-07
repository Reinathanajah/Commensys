import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../profile/profile_motion.dart';

/// Opens a centered frameless media lightbox: backdrop dims to 25% black first, then content opens cleanly to center.
Future<void> showFramelessMediaLightbox(
  BuildContext context, {
  required String barrierLabel,
  required Key closeButtonKey,
  required Widget Function(BuildContext ctx, double maxWidth, double maxHeight) contentBuilder,
}) {
  final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: const Color(0x40000000),
    transitionDuration: disable ? Duration.zero : const Duration(milliseconds: 280),
    pageBuilder: (ctx, _, __) {
      final view = MediaQuery.sizeOf(ctx);
      final maxW = (view.width - 104.0).clamp(160.0, 900.0);
      final maxH = (view.height - 104.0).clamp(160.0, 760.0);
      return CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(ctx).pop()},
        child: Focus(
          autofocus: true,
          child: SafeArea(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => Navigator.of(ctx).pop(),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Stack(
                    alignment: Alignment.topRight,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(38),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {},
                          child: contentBuilder(ctx, maxW, maxH),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Semantics(
                          button: true,
                          label: 'Tutup media',
                          child: IconButton(
                            key: closeButtonKey,
                            onPressed: () => Navigator.of(ctx).pop(),
                            tooltip: 'Tutup',
                            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                            padding: EdgeInsets.zero,
                            style: IconButton.styleFrom(backgroundColor: Colors.transparent, shadowColor: Colors.transparent),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 24,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Color(0xE60A1120), blurRadius: 3),
                                Shadow(color: Color(0xFF0A1120), offset: Offset(0, 1), blurRadius: 2),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, anim, _, child) {
      if (MediaQuery.maybeDisableAnimationsOf(ctx) ?? false) return child;
      final delayed = CurvedAnimation(parent: anim, curve: const Interval(0.26, 1.0, curve: kProfileGenieCurve), reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: delayed,
        child: ScaleTransition(scale: Tween<double>(begin: 0.88, end: 1.0).animate(delayed), child: child),
      );
    },
  );
}
