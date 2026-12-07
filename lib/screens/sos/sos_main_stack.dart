import 'package:flutter/material.dart';

import '../../services/audio/incident_audio_player_service.dart';
import '../../services/media/media_capture_controller.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../widgets/auth/widgets/commensys_canvas_backdrop.dart';
import '../../widgets/calls/call_page_exit_item.dart';
import '../../widgets/sos/home/calendar/home_activity_calendar_section.dart';
import '../../widgets/sos/home/home_profile_greeting_card.dart';
import '../../widgets/sos/home/home_see_ticket_pile.dart';
import '../../widgets/sos/home/inform_event/home_inform_event_box.dart';
import '../../widgets/sos/home/inform_event/inform_event_buffer_dialog.dart';
import '../../widgets/sos/home/stats/home_activity_stats_section.dart';
import 'sos_home_calendar_helper.dart';
import 'sos_screen_controller.dart';
import 'views/sos_active_bottom_drawer.dart';
import 'views/sos_home_overlays.dart';

class SosMainStack extends StatelessWidget {
  final SosScreenController controller;
  final MediaCaptureService? mediaService;
  final IncidentAudioPlayerService? audioPlayer;
  final UserRelationsController? relations;
  final VoidCallback? onOpenMap;
  final VoidCallback? onSignOut;
  final VoidCallback onVoiceReportTap;

  const SosMainStack({
    super.key, required this.controller, required this.mediaService, required this.audioPlayer,
    this.relations, this.onOpenMap, required this.onSignOut, required this.onVoiceReportTap,
  });

  @override
  Widget build(BuildContext context) {
    final session = controller.authSession?.currentSession;
    final identityKey = (session?.userId ?? '').isNotEmpty ? session!.userId : (session?.username ?? 'pelapor');
    final showDrawerPanel = controller.reporterMode != 'sos' && controller.reporterMode != 'countdown';

    return Stack(
      children: [
        Positioned.fill(
          child: CommensysCanvasBackdrop(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 720;
                final hPad = constraints.maxWidth < 360 ? 12.0 : 16.0;
                void openInformModal() => openInformEventBufferDialog(context, controller: controller, mediaService: mediaService);
                final pile = CallPageExitItem(
                  direction: CallExitDirection.left,
                  order: 2,
                  child: HomeSeeTicketPile(
                    entries: controller.homeTicketEntries,
                    allIncidents: controller.coherence?.recentIncidents ?? controller.homeFallbackIncidents,
                    isLoading: controller.isHomeTicketsLoading,
                    errorMessage: controller.homeTicketsError,
                    userRole: session?.role ?? 'reporter',
                    currentUserId: session?.userId,
                    api: controller.api,
                    authSession: controller.authSession,
                    relations: relations,
                    audioPlayer: controller.audioPlayer ?? audioPlayer,
                    authorizationHeader: session?.authorizationHeader,
                    onRefresh: controller.refreshHomeTickets,
                    onOpenForm: openInformModal,
                    onOpenMap: onOpenMap,
                    onDecision: controller.decideHomeTicket,
                  ),
                );
                final drawerBox = CallPageExitItem(
                  direction: CallExitDirection.right,
                  order: 2,
                  child: SosActiveBottomDrawer(
                    controller: controller,
                    mediaService: mediaService,
                    onVoiceReportTap: onVoiceReportTap,
                  ),
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 20),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1080),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CallPageExitItem(
                            direction: CallExitDirection.left,
                            order: 0,
                            child: HomeProfileGreetingCard(
                              displayName: session?.displayName ?? 'Warga Siaga',
                              identityKey: identityKey,
                              avatarData: session?.avatarData,
                              avatarColorHex: session?.avatarColor,
                              createdAt: session?.createdAt,
                              linkedin: session?.linkedin,
                              instagram: session?.instagram,
                              facebook: session?.facebook,
                              onAccountTap: () => controller.mutate(() => controller.activeBgOverlay = 'account'),
                            ),
                          ),
                          const SizedBox(height: 10),
                          CallPageExitItem(
                            direction: CallExitDirection.right,
                            order: 1,
                            child: HomeInformEventBox(onTap: openInformModal),
                          ),
                          const SizedBox(height: 10),
                          if (!showDrawerPanel)
                            pile
                          else if (isWide)
                            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: pile), const SizedBox(width: 18), Expanded(child: drawerBox)])
                          else ...[pile, const SizedBox(height: 10), drawerBox],
                          const SizedBox(height: 16),
                          CallPageExitItem(
                            direction: CallExitDirection.left,
                            order: 3,
                            child: HomeActivityCalendarSection(
                              data: controller.homeCalendar,
                              onRefresh: controller.refreshHomeCalendar,
                              onItemTap: (item) => openCalendarTicketDetail(context, controller, item, audioPlayer: audioPlayer, relations: relations, onOpenMap: onOpenMap),
                            ),
                          ),
                          const SizedBox(height: 16),
                          CallPageExitItem(
                            direction: CallExitDirection.right,
                            order: 3,
                            child: HomeActivityStatsSection(data: controller.homeStats, onRefresh: controller.refreshHomeStats),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned.fill(
          child: SosHomeOverlays(controller: controller, mediaService: mediaService, audioPlayer: audioPlayer, onSignOut: onSignOut),
        ),
      ],
    );
  }
}
