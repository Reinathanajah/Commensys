import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import '../../alerts/lapis_legit_stripes.dart';
import 'home_ticket_entry.dart';
import 'ticket_pile/kalceria_count_up_clock.dart';
import 'ticket_pile/ticket_pile_stage_style.dart';

class HomeTicketFrontCard extends StatelessWidget {
  final HomeTicketEntry entry;
  final int index;
  final int total;
  final bool isFront;
  final bool showLapisLegitStripes;
  final VoidCallback? onTap;
  final DateTime Function()? nowProvider;

  const HomeTicketFrontCard({
    super.key,
    required this.entry,
    required this.index,
    required this.total,
    this.isFront = true,
    this.showLapisLegitStripes = false,
    this.onTap,
    this.nowProvider,
  });

  @override
  Widget build(BuildContext context) {
    final inc = entry.incident;
    final stage = resolveTicketStageStyle(inc.status);
    final hasPhoto = (inc.photoUrl ?? '').isNotEmpty || inc.mediaItems.any((m) => m['kind'] == 'photo');
    final hasVideo = inc.hasVideo;
    final hasVoice = inc.isVoiceNote || (inc.voiceUrl ?? '').isNotEmpty;
    final catColor = entry.isEmergencyTicket ? AppTokens.p1Fill : AppTokens.navyCanvasMid;
    final stripeKeys = showLapisLegitStripes ? resolveLapisLegitStripeKeys(inc) : const <String>[];
    final leftInset = stripeKeys.isEmpty ? 14.0 : 12.0 + stripeKeys.length * kLapisStripeWidth;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: isFront
            ? const [
                BoxShadow(color: Color(0xFF94A3B8), offset: Offset(0, 3), blurRadius: 0),
                BoxShadow(color: Color(0x220A1938), offset: Offset(0, 6), blurRadius: 10),
              ]
            : const [
                BoxShadow(color: Color(0xFFCBD5E1), offset: Offset(0, 2), blurRadius: 0),
                BoxShadow(color: Color(0x140A1938), offset: Offset(0, 4), blurRadius: 6),
              ],
      ),
      child: Material(
        color: isFront ? Colors.white : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: isFront ? Key('home_ticket_front_card_${inc.id}') : null,
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              children: [
                Container(
                  padding: EdgeInsets.fromLTRB(leftInset, 12, 14, 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: isFront ? const Color(0xFFCBD5E1) : const Color(0xFFE2E8F0),
                      width: 1.25,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(entry.reporterLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(entry.categoryOnlyLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Arial', color: catColor, fontSize: 13, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text(formatCuratedSummary(inc.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 13, fontWeight: FontWeight.w400, height: 1.3)),
                      const SizedBox(height: 10),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Text(stage.label, style: TextStyle(fontFamily: 'Arial', color: stage.color, fontSize: 12, fontWeight: FontWeight.w700)),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (hasPhoto) ...[const Icon(Icons.photo_camera_rounded, size: 15, color: AppTokens.navyCanvasMid), const SizedBox(width: 4)],
                              if (hasVideo) ...[const Icon(Icons.videocam_rounded, size: 15, color: AppTokens.navyCanvasMid), const SizedBox(width: 4)],
                              if (hasVoice) ...[const Icon(Icons.graphic_eq_rounded, size: 15, color: AppTokens.navyCanvasMid), const SizedBox(width: 4)],
                              HomeTicketCountUpClock(
                                createdAt: inc.createdAt,
                                isFinished: stage.isFinished,
                                stageTimestamps: inc.stageTimestamps,
                                nowProvider: nowProvider,
                              ),
                              const SizedBox(width: 4),
                              Icon(Icons.chevron_right_rounded, key: isFront ? Key('ticket_detail_arrow_${inc.id}') : null, size: 17, color: Colors.black),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (stripeKeys.isNotEmpty) buildLapisLegitStripeOverlay(inc),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
