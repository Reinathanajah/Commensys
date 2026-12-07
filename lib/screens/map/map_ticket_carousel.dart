import 'package:flutter/material.dart';
import '../../models/incident.dart';
import '../../services/osrm/route_models.dart';
import '../../widgets/alerts/lapis_legit_stripes.dart';
import '../../widgets/map/osm_avatar_pin.dart';
import 'map_ticket_slide_card.dart';
/// Bottom/side Map Page event carousel flanked by bare large white arrows (hidden when locked to 1 event).
class MapTicketCarousel extends StatefulWidget {
  final List<Incident> incidents;
  final String? selectedIncidentId, currentUserId;
  final RouteResult? routeResult;
  final int selectedRouteIndex;
  final bool lockNavigation;
  final ValueChanged<int>? onSelectRouteIndex;
  final ValueChanged<Incident> onFocusIncident, onOpenIncidentDetail;
  final VoidCallback? onQuickSosTap;
  final MapAvatarInfo? selfAvatar;
  final Map<String, MapAvatarInfo> directoryAvatars;
  const MapTicketCarousel({
    super.key,
    required this.incidents,
    this.selectedIncidentId,
    this.currentUserId,
    this.routeResult,
    this.selectedRouteIndex = 0,
    this.lockNavigation = false,
    this.onSelectRouteIndex,
    required this.onFocusIncident,
    required this.onOpenIncidentDetail,
    this.onQuickSosTap,
    this.selfAvatar,
    this.directoryAvatars = const {},
  });
  @override
  State<MapTicketCarousel> createState() => _MapTicketCarouselState();
}
class _MapTicketCarouselState extends State<MapTicketCarousel> {
  int _index = 0;
  void _step(int delta, int total) {
    if (total <= 1) return;
    final currentPos = _resolvedIndex(total);
    final next = (currentPos + delta) % total;
    final resolved = next < 0 ? total - 1 : next;
    setState(() => _index = resolved);
    widget.onFocusIncident(widget.incidents[resolved]);
  }
  int _resolvedIndex(int total) {
    if (total <= 0) return 0;
    final selPos = widget.selectedIncidentId == null ? -1 : widget.incidents.indexWhere((i) => i.id == widget.selectedIncidentId);
    return selPos >= 0 ? selPos : _index.clamp(0, total - 1);
  }
  MapAvatarInfo? _resolvePosterAvatar(Incident inc) {
    final ref = inc.reporterRef?.trim() ?? '';
    final name = inc.reporterName.trim().toLowerCase();
    return (ref.isNotEmpty ? widget.directoryAvatars[ref] : null) ??
        (name.isNotEmpty ? widget.directoryAvatars[name] : null) ??
        ((ref.isNotEmpty && ref == widget.selfAvatar?.identityKey) ? widget.selfAvatar : null);
  }
  Widget _bareArrowBtn(Key key, String tip, IconData icon, VoidCallback? onTap) => IconButton(
    key: key,
    onPressed: onTap,
    tooltip: tip,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 44, height: 48),
    style: IconButton.styleFrom(
      backgroundColor: Colors.transparent,
      side: BorderSide.none,
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white.withValues(alpha: 0.35),
      shape: const CircleBorder(),
    ),
    icon: Icon(icon, size: 34, color: onTap != null ? Colors.white : Colors.white.withValues(alpha: 0.35)),
  );
  @override
  Widget build(BuildContext context) {
    final list = widget.incidents;
    final total = list.length;
    final safeIdx = _resolvedIndex(total);
    final current = total == 0 ? null : list[safeIdx];
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return AnimatedSwitcher(
      duration: disableAnim ? Duration.zero : const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim), child: child),
      ),
      child: current == null
          ? const SizedBox.shrink(key: ValueKey<String>('map_carousel_empty'))
          : Column(
              key: ValueKey<String>('map_carousel_${current.id}'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  key: const Key('map_ticket_carousel'),
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (!widget.lockNavigation)
                      _bareArrowBtn(const Key('map_carousel_prev_btn'), 'Tiket sebelumnya', Icons.chevron_left_rounded, total > 1 ? () => _step(-1, total) : null),
                    Expanded(
                      child: MapTicketSlideCard(
                        incident: current,
                        posterAvatar: _resolvePosterAvatar(current),
                        routeResult: widget.routeResult,
                        selectedRouteIndex: widget.selectedRouteIndex,
                        isTakenByCurrentUser: isActiveAcceptedByVolunteer(current, widget.currentUserId),
                        onOpenDetail: () => widget.onOpenIncidentDetail(current),
                      ),
                    ),
                    if (!widget.lockNavigation)
                      _bareArrowBtn(const Key('map_carousel_next_btn'), 'Tiket berikutnya', Icons.chevron_right_rounded, total > 1 ? () => _step(1, total) : null),
                  ],
                ),
              ],
            ),
    );
  }
}
