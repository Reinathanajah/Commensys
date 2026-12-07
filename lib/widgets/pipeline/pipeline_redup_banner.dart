import 'package:flutter/material.dart';

import '../../models/incident.dart';
export 'pipeline_status_panel.dart';
import '../../theme/app_tokens.dart';

/// Displays pipeline-driven redup-state feedback that clears once backend confirms broadcast/acceptance.
class PipelineRedupBanner extends StatelessWidget {
  final Incident incident;

  const PipelineRedupBanner({super.key, required this.incident});

  @override
  Widget build(BuildContext context) {
    final confirmed = incident.isPipelineConfirmedByBackend;
    final label = confirmed
        ? 'Terhubung real-time, peta tetap jernih & terpantau'
        : 'Memverifikasi siaran posko, mode redup sementara aktif';
    final bgColor = confirmed
        ? AppTokens.accHighBadge.withValues(alpha: 0.14)
        : AppTokens.p2Fill.withValues(alpha: 0.14);
    final borderColor = confirmed ? AppTokens.accHighBadge : AppTokens.p2Fill;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            confirmed ? Icons.verified_rounded : Icons.sync_rounded,
            size: 14,
            color: borderColor,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
