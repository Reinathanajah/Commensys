import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';

/// Pure white side-by-side 50/50 boxes exposing direct Change Password and Delete Account actions.
class ProfileDangerZone extends StatelessWidget {
  final VoidCallback onOpenChangePassword;
  final VoidCallback onRequestDeleteAccount;

  const ProfileDangerZone({
    super.key,
    required this.onOpenChangePassword,
    required this.onRequestDeleteAccount,
  });

  static Widget _actionBox({
    required Key key,
    required String label,
    required Color textColor,
    required VoidCallback onTap,
  }) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppTokens.cardBorderSoft, width: 1.25),
      boxShadow: const [
        BoxShadow(color: AppTokens.navyCanvasMid, blurRadius: 0, offset: Offset(0, 3)),
        BoxShadow(color: Color(0x1C0A1938), blurRadius: 16, offset: Offset(0, 6)),
      ],
    ),
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(17),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Arial',
                  color: textColor,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final pwdBox = _actionBox(
      key: const Key('danger_toggle_password'),
      label: 'Change Password',
      textColor: AppTokens.navyCanvasTop,
      onTap: onOpenChangePassword,
    );
    final delBox = _actionBox(
      key: const Key('danger_toggle_delete'),
      label: 'Delete Account',
      textColor: const Color(0xFFB42318),
      onTap: onRequestDeleteAccount,
    );

    return LayoutBuilder(
      builder: (_, constraints) {
        if (constraints.maxWidth < 210) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [pwdBox, const SizedBox(height: 10), delBox],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: pwdBox),
              const SizedBox(width: 10),
              Expanded(child: delBox),
            ],
          ),
        );
      },
    );
  }
}
