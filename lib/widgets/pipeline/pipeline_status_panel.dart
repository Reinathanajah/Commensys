import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../theme/app_tokens.dart';
import 'pipeline_redup_banner.dart';
import 'pipeline_stepper.dart';

/// Panel status pipeline bersama untuk kartu pelapor dan tanda terima.
class PipelineStatusPanel extends StatelessWidget {
  final Incident incident;
  final Color? backgroundColor;
  final EdgeInsetsGeometry padding;

  const PipelineStatusPanel({
    super.key,
    required this.incident,
    this.backgroundColor,
    this.padding = const EdgeInsets.all(8),
  });

  @override
  Widget build(BuildContext context) {
    final volunteerSummary = incident.acceptedVolunteers.isNotEmpty
        ? '${incident.acceptedVolunteers.length} Relawan Aktif'
        : (incident.offeredVolunteers.isNotEmpty
              ? 'Ditawarkan ke ${incident.offeredVolunteers.length} Relawan'
              : null);
    final panelContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        PipelineRedupBanner(
          key: ValueKey('redup_${incident.id}'),
          incident: incident,
        ),
        const SizedBox(height: 8),
        PipelineStepper(incident: incident),
        if (volunteerSummary != null) ...[
          const SizedBox(height: 6),
          Text(
            volunteerSummary,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppTokens.inkSubtle,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
    if (backgroundColor == null) return panelContent;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: panelContent,
    );
  }
}
