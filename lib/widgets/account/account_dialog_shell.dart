import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import '../profile/profile_motion.dart';

class AccountDialogShell extends StatelessWidget {
  final Widget child;
  const AccountDialogShell({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ProfileGenieReveal(
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        elevation: 0,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 400),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: AppTokens.navyCanvasTop,
            boxShadow: const [BoxShadow(color: Color(0x400A1938), blurRadius: 24, offset: Offset(0, 10))],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: CommensysCanvasBackdrop(
              child: SingleChildScrollView(padding: const EdgeInsets.all(22), child: child),
            ),
          ),
        ),
      ),
    );
  }
}
