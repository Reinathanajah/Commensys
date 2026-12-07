import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../theme/app_tokens.dart';

/// Canonical live pipeline progress stepper for reporter & responder receipts.
class PipelineStepper extends StatelessWidget {
  final Incident incident;

  const PipelineStepper({super.key, required this.incident});

  @override
  Widget build(BuildContext context) {
    final stages = [
      (
        'Terkirim',
        incident.stageTimestamps.containsKey('acknowledged') ||
            incident.status.isNotEmpty,
      ),
      (
        'Triase',
        incident.stageTimestamps.containsKey('triaged') ||
            incident.needsReview ||
            const {'triaged', 'broadcast', 'offered', 'accepted', 'resolved'}
                .contains(incident.status),
      ),
      (
        'Disiarkan',
        incident.stageTimestamps.containsKey('broadcast') ||
            const {'broadcast', 'offered', 'accepted', 'resolved'}
                .contains(incident.status),
      ),
      (
        'Ditawarkan',
        incident.stageTimestamps.containsKey('offered') ||
            incident.offeredVolunteers.isNotEmpty ||
            (incident.offeredTo?.isNotEmpty ?? false) ||
            const {'offered', 'accepted', 'resolved'}.contains(incident.status),
      ),
      (
        'Relawan',
        incident.stageTimestamps.containsKey('accepted') ||
            incident.acceptedVolunteers.isNotEmpty ||
            const {'accepted', 'resolved'}.contains(incident.status),
      ),
      (
        'Selesai',
        incident.stageTimestamps.containsKey('resolved') ||
            incident.status == 'resolved',
      ),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTokens.borderCard.withValues(alpha: 0.45)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runAlignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: stages.map((entry) {
          final done = entry.$2;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? AppTokens.accHighBadge : Colors.transparent,
                  border: Border.all(color: done ? AppTokens.accHighBadge : Colors.white54, width: 1.5),
                ),
                child: done ? const Icon(Icons.check, size: 11, color: Colors.white) : null,
              ),
              const SizedBox(height: 4),
              Text(
                entry.$1,
                style: TextStyle(
                  color: done ? Colors.white : Colors.white54,
                  fontSize: 9.5,
                  fontWeight: done ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }
}
