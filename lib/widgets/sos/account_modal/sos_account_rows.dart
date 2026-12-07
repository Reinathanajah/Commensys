import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import '../../profile/profile_ui_kit.dart';

export 'sos_account_avatar.dart';
export 'sos_account_stats.dart';

class SosAccountInfoRow extends StatelessWidget {
  final String label;
  final String value;
  final Widget? valueWidget;
  final bool isMono;
  final IconData icon;
  final bool showDivider;

  const SosAccountInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.valueWidget,
    this.isMono = false,
    this.icon = Icons.info_rounded,
    this.showDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    return ProfileInfoRow(
      icon: icon,
      label: label,
      value: value,
      valueWidget: valueWidget,
      isMono: isMono,
      compact: true,
      showDivider: showDivider,
      badgeColor: AppTokens.royalBlueAccent,
    );
  }
}
