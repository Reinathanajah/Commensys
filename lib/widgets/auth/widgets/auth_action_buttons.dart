import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import '../../profile/profile_motion.dart';

/// Enterprise crisp white CTA button over Commensys deep blue canvas with subtle offset bevel.
class AuthActionButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;
  final bool enabled;

  const AuthActionButton({super.key, required this.label, required this.onPressed, this.enabled = true});

  @override
  Widget build(BuildContext context) {
    final bgColor = enabled ? Colors.white : const Color(0xFFCBD5E1);
    final fgColor = enabled ? AppTokens.navyCanvasTop : const Color(0xFF475569);
    return ProfilePressFeedback(
      enabled: enabled,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: enabled
              ? const [
                  BoxShadow(color: Color(0xFF93C5FD), offset: Offset(0, 3), blurRadius: 0),
                  BoxShadow(color: Color(0x330A1938), offset: Offset(0, 8), blurRadius: 18),
                ]
              : const [],
        ),
        child: Material(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, color: fgColor, fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared accessible light-rose error notice over deep blue canvas (liveRegion announced, WCAG AA).
class AuthErrorNotice extends StatelessWidget {
  final String message;

  const AuthErrorNotice({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      liveRegion: true,
      container: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: disable ? 1.0 : 0.96, end: 1.0),
        duration: disable ? Duration.zero : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.error_outline_rounded, size: 16, color: Color(0xFFFEE2E2)),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFFEE2E2), fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.35),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
