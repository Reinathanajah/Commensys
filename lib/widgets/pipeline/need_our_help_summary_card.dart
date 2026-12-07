import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../theme/app_tokens.dart';
import '../map/resolved_location_helper.dart';
import 'pipeline_redup_banner.dart';

/// Commensys ServiceConfirmationStep ("Need Our Help") summary card with zero neon glow.
class NeedOurHelpSummaryCard extends StatelessWidget {
  final Incident incident;
  final VoidCallback? onNewReport;
  final VoidCallback? onFocusMap;

  const NeedOurHelpSummaryCard({
    super.key,
    required this.incident,
    this.onNewReport,
    this.onFocusMap,
  });

  Widget _metaRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: AppTokens.inkSecondary, fontSize: 11.5, fontWeight: FontWeight.w600)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTokens.inkPrimary, fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPhoto = (incident.photoPath ?? '').isNotEmpty || (incident.photoMimeType ?? '').isNotEmpty;
    final hasVoice = incident.isVoiceNote || (incident.voiceUrl ?? '').isNotEmpty;
    final mediaLabel = [if (hasPhoto) 'Foto', if (hasVoice) 'Suara'].join(' + ');

    return Container(
      key: const Key('need_our_help_summary_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTokens.bgSurface,
        borderRadius: BorderRadius.circular(AppTokens.radiusModal),
        border: Border.all(color: AppTokens.borderCard, width: 1.5),
        boxShadow: const [BoxShadow(color: Color(0x140F172A), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.assignment_turned_in_rounded, color: AppTokens.actionPrimary, size: 18),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Ringkasan Laporan Darurat',
                  style: TextStyle(color: AppTokens.inkPrimary, fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ),
              Text(incident.formattedTicketId, style: const TextStyle(color: AppTokens.inkSecondary, fontSize: 11, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 10),
          _metaRow('Kategori & Urgensi', '${incident.category} • ${incident.urgency}'),
          _metaRow('Lokasi', normalizeDisplayLocationName(incident.locationName, incident.latitude, incident.longitude)),
          _metaRow('Lampiran Bukti', mediaLabel.isEmpty ? 'Tanpa lampiran' : mediaLabel),
          const SizedBox(height: 10),
          PipelineStatusPanel(
            incident: incident,
            backgroundColor: AppTokens.ribbonBg,
          ),
          if (onFocusMap != null || onNewReport != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (onFocusMap != null)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onFocusMap,
                      style: OutlinedButton.styleFrom(side: const BorderSide(color: AppTokens.borderMedium)),
                      child: const Text('Lihat Peta'),
                    ),
                  ),
                if (onFocusMap != null && onNewReport != null) const SizedBox(width: 8),
                if (onNewReport != null)
                  Expanded(
                    child: FilledButton(
                      onPressed: onNewReport,
                      style: FilledButton.styleFrom(backgroundColor: AppTokens.actionPrimary),
                      child: const Text('Laporan Baru'),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
