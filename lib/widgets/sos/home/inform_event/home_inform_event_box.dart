import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import '../../../profile/profile_motion.dart';

/// Unified Segment-1 Homepage entry box replacing the redundant BackupSelasa SOS button
/// by launching the 2-step transient event & P1 SOS buffer modal.
class HomeInformEventBox extends StatelessWidget {
  final VoidCallback onTap;

  const HomeInformEventBox({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ProfilePressFeedback(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(color: Color(0xFF0E295E), offset: Offset(0, 3), blurRadius: 0),
            BoxShadow(color: Color(0x1C0A1938), offset: Offset(0, 6), blurRadius: 14),
          ],
        ),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            key: const Key('home_inform_event_box'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: Container(
              constraints: const BoxConstraints(minHeight: 68),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTokens.cardBorderSoft, width: 1.3),
              ),
              child: const Row(
                children: [
                  Icon(Icons.campaign_rounded, color: AppTokens.royalBlueAccent, size: 30),
                  SizedBox(width: 14),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(
                          fontFamily: 'Arial',
                          fontFamilyFallback: AppTokens.fontStack,
                          fontSize: 19.0,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                          letterSpacing: -0.2,
                        ),
                        children: [
                          TextSpan(text: 'Inform an\n', style: TextStyle(color: AppTokens.navyCanvasTop)),
                          TextSpan(text: 'Event', style: TextStyle(color: AppTokens.p1Fill)),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(width: 10),
                  Icon(Icons.chevron_right_rounded, size: 30, color: AppTokens.royalBlueAccent),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
