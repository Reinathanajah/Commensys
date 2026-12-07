import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../models/incident.dart';
import '../../../services/api_client.dart';
import '../../../services/audio/incident_audio_player_service.dart';
import '../../../services/auth_session_service.dart';
import '../../../services/relations/user_relations_controller.dart';
import '../../../theme/app_tokens.dart';
import 'home_ticket_detail_dialog.dart';
import 'home_ticket_entry.dart';
import 'home_ticket_front_card.dart';
import 'home_ticket_pile_controls.dart';
import 'incident_media_prefetch.dart';
import 'ticket_pile/dashed_empty_ticket_box.dart';

class HomeSeeTicketPile extends StatefulWidget {
  final List<HomeTicketEntry> entries;
  final List<Incident> allIncidents;
  final bool isLoading, userRoleFallback = false;
  final String? errorMessage, authorizationHeader, currentUserId;
  final String userRole;
  final ApiClient? api;
  final AuthSessionService? authSession;
  final UserRelationsController? relations;
  final IncidentAudioPlayerService? audioPlayer;
  final VoidCallback onRefresh;
  final VoidCallback? onOpenForm, onOpenMap;
  final Future<void> Function(HomeTicketEntry entry, String actionType)? onDecision;

  const HomeSeeTicketPile({
    super.key, required this.entries, this.allIncidents = const <Incident>[], required this.isLoading, this.errorMessage,
    required this.userRole, this.currentUserId, this.api, this.authSession, this.relations, this.audioPlayer, this.authorizationHeader,
    required this.onRefresh, this.onOpenForm, this.onOpenMap, this.onDecision,
  });

  @override
  State<HomeSeeTicketPile> createState() => _HomeSeeTicketPileState();
}

class _HomeSeeTicketPileState extends State<HomeSeeTicketPile> {
  int _activeIndex = 0;

  bool _animateSpinner() => !WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');

  List<HomeTicketEntry> get _visibleEntries => widget.relations == null
      ? widget.entries
      : widget.entries.where((e) => !widget.relations!.isAuthorHidden(e.incident.reporterRef)).toList();

  void _step(int delta) {
    final visible = _visibleEntries;
    if (visible.isEmpty) return;
    final next = (_activeIndex + delta + visible.length) % visible.length;
    setState(() => _activeIndex = next);
    SemanticsService.sendAnnouncement(View.of(context), 'Tiket ${next + 1} dari ${visible.length}', Directionality.of(context));
  }

  Widget _buildBackCard(HomeTicketEntry e, int idx, int total, double y, double angle, double inset) => Transform.translate(
    offset: Offset(0, y),
    child: Transform.rotate(
      angle: angle,
      child: Padding(padding: EdgeInsets.symmetric(horizontal: inset), child: HomeTicketFrontCard(entry: e, index: idx, total: total, isFront: false)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final rel = widget.relations;
    return rel == null ? _buildContainer(context) : ListenableBuilder(listenable: rel, builder: (ctx, _) => _buildContainer(ctx));
  }

  Widget _buildContainer(BuildContext context) {
    final entries = _visibleEntries;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) warmIncidentMediaBatch(context, entries.map((e) => e.incident), authorizationHeader: widget.authorizationHeader, audioPlayer: widget.audioPlayer);
    });
    final idx = entries.isEmpty ? 0 : _activeIndex.clamp(0, entries.length - 1);
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: AppTokens.navyCanvasMid, offset: Offset(0, 3), blurRadius: 0), BoxShadow(color: Color(0x1C0A1938), offset: Offset(0, 6), blurRadius: 12)]),
      child: Container(
        key: const Key('home_see_ticket_container'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), border: Border.all(color: AppTokens.cardBorderSoft, width: 1.3)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                HomeSeeTicketBox(count: entries.length),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  HomePileArrowButton(key: const Key('home_pile_refresh_btn'), icon: Icons.refresh_rounded, tooltip: 'Muat ulang tiket', onTap: widget.onRefresh),
                  const SizedBox(width: 2),
                  HomePileArrowButton(key: const Key('home_pile_up_btn'), icon: Icons.keyboard_arrow_up_rounded, tooltip: 'Kartu sebelumnya', onTap: entries.length > 1 ? () => _step(-1) : null),
                  const SizedBox(width: 2),
                  HomePileArrowButton(key: const Key('home_pile_down_btn'), icon: Icons.keyboard_arrow_down_rounded, tooltip: 'Kartu berikutnya', onTap: entries.length > 1 ? () => _step(1) : null),
                ]),
              ],
            ),
            const SizedBox(height: 12),
            if (entries.isEmpty)
              HomeTicketEmptyOrStatusCard(isLoading: widget.isLoading, animateSpinner: _animateSpinner(), errorMessage: widget.errorMessage, onRefresh: widget.onRefresh, onOpenForm: widget.onOpenForm)
            else
              Semantics(
                label: 'Tumpukan tiket aktif, ${entries.length} tiket',
                container: true,
                child: GestureDetector(
                  key: const Key('home_ticket_pile'),
                  onVerticalDragEnd: entries.length > 1 ? (d) => _step((d.primaryVelocity ?? 0) < 0 ? 1 : -1) : null,
                  child: RepaintBoundary(
                    child: Stack(clipBehavior: Clip.none, children: [
                      if (entries.length > 2) _buildBackCard(entries[(idx + 2) % entries.length], (idx + 2) % entries.length, entries.length, 14, -0.02, 10),
                      if (entries.length > 1) _buildBackCard(entries[(idx + 1) % entries.length], (idx + 1) % entries.length, entries.length, 7, 0.016, 5),
                      Semantics(
                        button: true,
                        label: 'Tiket ${idx + 1} dari ${entries.length}: ${entries[idx].reporterLabel}, ${entries[idx].categoryOnlyLabel}',
                        child: AnimatedSwitcher(
                          duration: disableAnim ? Duration.zero : const Duration(milliseconds: 200),
                          child: HomeTicketFrontCard(
                            key: ValueKey('pile_${entries[idx].incident.id}'),
                            entry: entries[idx],
                            index: idx,
                            total: entries.length,
                            onTap: () => showHomeTicketDetailDialog(
                              context, entry: entries[idx], userRole: widget.userRole, currentUserId: widget.currentUserId,
                              api: widget.api, authSession: widget.authSession, relations: widget.relations, allIncidents: widget.allIncidents,
                              audioPlayer: widget.audioPlayer, authorizationHeader: widget.authorizationHeader,
                              onOpenMap: widget.onOpenMap, onDecision: widget.onDecision == null ? null : (action) => widget.onDecision!(entries[idx], action),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            if (entries.length > 1) const SizedBox(height: 14),
          ],
        ),
      ),
    );
  }
}
