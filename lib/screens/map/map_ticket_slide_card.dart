import 'package:flutter/material.dart';
import '../../models/incident.dart';
import '../../services/osrm/route_models.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/alerts/lapis_legit_stripes.dart';
import '../../widgets/map/osm_avatar_pin.dart';
import '../../widgets/profile/commensys_avatar.dart';
import '../../widgets/sos/home/home_ticket_entry.dart';
import '../../widgets/sos/home/ticket_pile/recommendation_status_badge.dart';
import '../../widgets/sos/home/ticket_pile/ticket_pile_stage_style.dart';
/// Compact white event card for Map Page with half-overlapping reporter avatar, Lapis Legit stripes,
/// and right-aligned See Details action (without green distance/ETA box).
class MapTicketSlideCard extends StatelessWidget {
  final Incident incident;
  final MapAvatarInfo? posterAvatar;
  final RouteResult? routeResult;
  final int selectedRouteIndex;
  final bool isTakenByCurrentUser;
  final VoidCallback onOpenDetail;
  const MapTicketSlideCard({
    super.key,
    required this.incident,
    this.posterAvatar,
    this.routeResult,
    this.selectedRouteIndex = 0,
    this.isTakenByCurrentUser = false,
    required this.onOpenDetail,
  });
  Widget _badgePill({Key? badgeKey, required String label, required Color color}) => Container(
    key: badgeKey,
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
  );
  @override
  Widget build(BuildContext context) {
    final entry = HomeTicketEntry(incident: incident);
    final priority = resolveTicketPriorityBadge(incident.urgency);
    final isRecommended = isIncidentRecommendedStripe(incident);
    final stripeKeys = resolveLapisLegitStripeKeys(incident);
    final leftStripeWidth = stripeKeys.length * kLapisStripeWidth;
    final leftInset = stripeKeys.isEmpty ? 12.0 : 10.0 + leftStripeWidth;
    final catColor = entry.isEmergencyTicket ? AppTokens.p1Fill : AppTokens.navyCanvasMid;
    final posterId = (incident.reporterRef?.trim().isNotEmpty == true) ? incident.reporterRef! : entry.reporterLabel;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: const [BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 3))]),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                key: Key('map_ticket_card_${incident.id}'),
                onTap: onOpenDetail,
                borderRadius: BorderRadius.circular(18),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Stack(
                    children: [
                      Container(
                        padding: EdgeInsets.fromLTRB(leftInset, 26, isTakenByCurrentUser ? 12 : 10, isTakenByCurrentUser ? 10 : 8),
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: AppTokens.cardBorderSoft, width: 1.25)),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(entry.reporterLabel, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 14.5, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text(formatCuratedSummary(incident.title), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 12.5, fontWeight: FontWeight.w400, height: 1.2)),
                            const SizedBox(height: 6),
                            Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  key: Key('map_ticket_badges_${incident.id}'),
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _badgePill(badgeKey: Key('map_ticket_cat_${incident.id}'), label: entry.categoryOnlyLabel, color: catColor),
                                    const SizedBox(width: 5),
                                    _badgePill(badgeKey: Key('map_ticket_triage_${incident.id}'), label: priority.label, color: priority.color),
                                    if (isRecommended) ...[
                                      const SizedBox(width: 5),
                                      _badgePill(badgeKey: Key('map_ticket_rec_${incident.id}'), label: 'Recommended', color: AppTokens.royalBlueAccent),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerRight,
                              child: InkWell(
                                key: Key('map_ticket_see_details_${incident.id}'),
                                onTap: onOpenDetail,
                                borderRadius: BorderRadius.circular(6),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                  child: Text(
                                    'See Details',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(fontFamily: 'Arial', color: AppTokens.royalBlueAccent, fontSize: 12, fontWeight: FontWeight.w400),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (stripeKeys.isNotEmpty) buildLapisLegitStripeOverlay(incident),
                      if (isTakenByCurrentUser)
                        ...buildTakenEventOuterRedStripeOverlays(
                          incident,
                          leftStripeWidth: leftStripeWidth,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          child: GestureDetector(
            key: Key('map_ticket_poster_overlap_${incident.id}'),
            onTap: onOpenDetail,
            child: DecoratedBox(
              decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x330A1938), blurRadius: 8, offset: Offset(0, 3))]),
              child: CommensysAvatar(avatarData: posterAvatar?.avatarData, identityKey: posterAvatar?.identityKey ?? posterId, avatarColorHex: posterAvatar?.avatarColor, size: 40, borderWidth: 2.5, borderColor: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}
