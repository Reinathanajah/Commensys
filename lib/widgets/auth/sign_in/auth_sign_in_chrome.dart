import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';

class AuthSwitchModeFooter extends StatelessWidget {
  final String prompt;
  final String actionLabel;
  final VoidCallback onTap;

  const AuthSwitchModeFooter({super.key, required this.prompt, required this.actionLabel, required this.onTap});

  @override
  Widget build(BuildContext context) {
    const strut = StrutStyle(fontFamily: 'Arial', fontSize: 13, height: 1.25, forceStrutHeight: true);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            widthFactor: 1,
            child: Text(
              prompt.trimRight(),
              strutStyle: strut,
              style: const TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, color: Color(0xFFE2E8F0), fontSize: 13, height: 1.25),
            ),
          ),
        ),
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Center(
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Text(
                  actionLabel,
                  strutStyle: strut,
                  style: const TextStyle(
                    fontFamily: 'Arial',
                    fontFamilyFallback: AppTokens.fontStack,
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    height: 1.25,
                    decoration: TextDecoration.underline,
                    decorationColor: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class AuthSignInFooter extends StatelessWidget {
  final VoidCallback onSwitchToSignUp;

  const AuthSignInFooter({super.key, required this.onSwitchToSignUp});

  @override
  Widget build(BuildContext context) => AuthSwitchModeFooter(
    prompt: 'Belum punya akun? ', actionLabel: 'Sign Up', onTap: onSwitchToSignUp,
  );
}
