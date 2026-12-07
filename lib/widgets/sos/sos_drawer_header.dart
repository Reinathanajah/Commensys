import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

class SosDrawerHeader extends StatelessWidget {
  final VoidCallback? onSwitchToCommunity;
  final VoidCallback onVoiceReportTap;

  const SosDrawerHeader({
    super.key,
    this.onSwitchToCommunity,
    required this.onVoiceReportTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFCBD5E1),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Formulir Laporan Kejadian',
                style: TextStyle(
                  color: Color(0xFF1F2328),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
            ),
            if (onSwitchToCommunity != null) ...[
              Semantics(
                button: true,
                label: 'Buka direktori warga',
                child: InkWell(
                  onTap: onSwitchToCommunity,
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                    child: Center(
                      widthFactor: 1.0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF1A7F37)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.groups_rounded, size: 13, color: Color(0xFF1A7F37)),
                            SizedBox(width: 4),
                            Text('Warga', style: TextStyle(color: Color(0xFF1A7F37), fontSize: 10.5, fontWeight: FontWeight.w800)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
            Tooltip(
              message: 'Laporan Suara',
              child: InkWell(
                onTap: onVoiceReportTap,
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F8FA),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTokens.controlBorder),
                      ),
                      child: const Icon(Icons.mic_rounded, color: Color(0xFF0969DA), size: 17),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
