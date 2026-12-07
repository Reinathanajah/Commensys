import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import '../../widgets/profile/profile_motion.dart';

/// Post-intro editorial welcome masthead aligned in the middle-upper canvas band
/// with 50%-width primary actions and clean typography.
class AuthWelcomeView extends StatelessWidget {
  final VoidCallback onLogin;
  final VoidCallback onRegister;

  const AuthWelcomeView({super.key, required this.onLogin, required this.onRegister});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: const Text.rich(
            TextSpan(
              style: TextStyle(
                fontFamily: 'Arial',
                fontFamilyFallback: AppTokens.fontStack,
                fontSize: 34,
                height: 1.16,
                color: Colors.white,
                letterSpacing: -0.4,
              ),
              children: [
                TextSpan(text: 'Welcome to ', style: TextStyle(fontWeight: FontWeight.w400)),
                TextSpan(text: 'Commensys', style: TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Koordinasi laporan darurat warga dan respons relawan terdekat.',
          style: TextStyle(
            fontFamily: 'Arial',
            fontFamilyFallback: AppTokens.fontStack,
            fontSize: 15,
            height: 1.45,
            color: Color(0xFFE2E8F0),
            fontWeight: FontWeight.w400,
          ),
        ),
        const SizedBox(height: 24),
        Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: 0.5,
            child: ProfilePressFeedback(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(color: Color(0xFF93C5FD), offset: Offset(0, 3), blurRadius: 0),
                    BoxShadow(color: Color(0x330A1938), offset: Offset(0, 8), blurRadius: 18),
                  ],
                ),
                child: ElevatedButton(
                  onPressed: onLogin,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppTokens.navyCanvasTop,
                    elevation: 0,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    textStyle: const TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  child: const Text('Login'),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: 0.5,
            child: ProfilePressFeedback(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [BoxShadow(color: Color(0xFF0A1938), offset: Offset(0, 3), blurRadius: 0)],
                ),
                child: OutlinedButton(
                  onPressed: onRegister,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: AppTokens.navyCanvasMid,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    side: const BorderSide(color: AppTokens.cardBorderSoft, width: 1.4),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    textStyle: const TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  child: const Text('Register'),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
