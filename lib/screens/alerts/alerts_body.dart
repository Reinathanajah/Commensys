import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/audio/incident_audio_player_service.dart';
import '../../services/offline/offline_submission_queue.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/alerts/alerts_filter_bar.dart';
import '../../widgets/alerts/alerts_lapis_legend.dart';
import '../../widgets/alerts/alerts_list_view.dart';
import '../../widgets/calls/call_page_exit_item.dart';
import '../../widgets/sos/home/incident_media_prefetch.dart';

class AlertsScreenBody extends StatelessWidget {
  final ApiClient api;
  final OfflineSubmissionQueue? offlineQueue;
  final IncidentAudioPlayerService? audioPlayer;
  final String filter;
  final String? role;
  final String? currentUserId;
  final String? authHeader;
  final String? errorMessage;
  final bool loading;
  final bool pressingResolved;
  final GlobalKey? resolvedPillKey;
  final List<Incident> items;
  final List<Incident> allIncidents;
  final ValueChanged<String> onSelectFilter;
  final Future<void> Function() onRefresh;
  final Future<void> Function()? onFlushQueue;
  final void Function(Incident inc)? onTapIncident;
  final Future<void> Function(Future<Map<String, dynamic>> Function(String auth) call) onPerformAction;

  const AlertsScreenBody({
    super.key,
    required this.api,
    this.offlineQueue,
    this.audioPlayer,
    required this.filter,
    this.role,
    this.currentUserId,
    this.authHeader,
    this.errorMessage,
    required this.loading,
    this.pressingResolved = false,
    this.resolvedPillKey,
    required this.items,
    this.allIncidents = const <Incident>[],
    required this.onSelectFilter,
    required this.onRefresh,
    this.onFlushQueue,
    this.onTapIncident,
    required this.onPerformAction,
  });

  @override
  Widget build(BuildContext context) {
    warmIncidentMediaBatch(
      context,
      items,
      authorizationHeader: authHeader,
      audioPlayer: audioPlayer,
    );
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: AppTokens.brandCanvasGradient),
      child: Column(
        children: [
          const SizedBox(height: 6),
          CallPageExitItem(
            direction: CallExitDirection.left,
            order: 0,
            child: AlertsFilterBar(
              selectedFilter: filter,
              isVolunteer: role == 'volunteer',
              pressingResolved: pressingResolved,
              resolvedPillKey: resolvedPillKey,
              onSelect: onSelectFilter,
            ),
          ),
          const CallPageExitItem(
            direction: CallExitDirection.right,
            order: 1,
            child: AlertsLapisLegitLegend(),
          ),
          Expanded(
            child: CallPageExitItem(
              direction: CallExitDirection.left,
              order: 2,
              child: AlertsListView(
                loading: loading,
                items: items,
                isVolunteer: role == 'volunteer',
                currentUserId: currentUserId,
                audioPlayer: audioPlayer,
                authorizationHeader: authHeader,
                onRefresh: onRefresh,
                onAccept: (i) => onPerformAction((a) => api.acceptAssignment(incidentId: i.id, authorizationHeader: a)),
                onReject: (i) => onPerformAction((a) => api.rejectAssignment(incidentId: i.id, authorizationHeader: a)),
                onResolve: (i) => onPerformAction((a) => api.resolveIncident(incidentId: i.id, authorizationHeader: a)),
                onCancel: (i) => onPerformAction((a) => api.cancelIncident(incidentId: i.id, authorizationHeader: a)),
                onTap: onTapIncident,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
