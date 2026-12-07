import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';

/// Frameless white-on-blue Auth section shell rendered directly over CommensysCanvasBackdrop.
class AuthFormCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final Color? subtitleColor;
  final VoidCallback? onBack;
  final Widget child;

  const AuthFormCard({
    super.key,
    required this.title,
    required this.subtitle,
    this.subtitleColor,
    this.onBack,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 360;
    final hPad = compact ? 4.0 : 8.0;
    return Padding(
      key: Key('auth_frameless_section_$title'),
      padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (onBack != null)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: IconButton(
                    onPressed: onBack,
                    tooltip: 'Kembali',
                    constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: Colors.white),
                    icon: const Icon(Icons.arrow_back_rounded, size: 22, color: Colors.white),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: 'Arial',
                        fontFamilyFallback: AppTokens.fontStack,
                        color: Colors.white,
                        fontSize: compact ? 23 : 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontFamily: 'Arial',
                          fontFamilyFallback: AppTokens.fontStack,
                          color: subtitleColor ?? const Color(0xFFE2E8F0),
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}
