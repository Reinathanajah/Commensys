import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../services/media_capture_service.dart';
import '../../services/offline/offline_submission_queue.dart';
import '../../services/websocket_service.dart';
import '../../widgets/calls/call_page_exit_item.dart';
import '../../widgets/profile/profile_motion.dart';
import 'settings_profile_card.dart';
import 'settings_profile_overlay.dart';

/// Focused Profile / Settings layout without redundant language, location, handoff, survey, or server cards.
class SettingsCardsLayout extends StatelessWidget {
  final AuthSessionService? authSession;
  final ApiClient? api;
  final CoordinationSocket? socket;
  final OfflineSubmissionQueue? offlineQueue;
  final MediaCaptureService? mediaService;
  final LocationPermission? permission;
  final bool? serviceEnabled;
  final bool loadingLocation;
  final String? locationMessage;
  final VoidCallback onActivateLocation, onOpenLocationSettings;
  final void Function(Incident incident)? onQueuedSynced;
  final VoidCallback? onSignedOut, onOpenPhoneDummyHome;

  const SettingsCardsLayout({
    super.key,
    required this.authSession, required this.api, required this.socket,
    required this.offlineQueue, required this.mediaService,
    required this.permission, required this.serviceEnabled, required this.loadingLocation,
    required this.locationMessage, required this.onActivateLocation,
    required this.onOpenLocationSettings, required this.onQueuedSynced, required this.onSignedOut,
    this.onOpenPhoneDummyHome,
  });

  @override
  Widget build(BuildContext context) {
    final profileCard = CallPageExitItem(
      direction: CallExitDirection.right,
      order: 1,
      child: ProfileGenieReveal(
        order: 0,
        child: SettingsProfileCard(
          authSession: authSession,
          api: api,
          onSignedOut: onSignedOut,
          onEditProfile: () async {
            await showSettingsProfileEditorDialog(
              context,
              authSession: authSession,
              api: api,
              mediaService: mediaService,
              onSignedOut: onSignedOut,
            );
          },
        ),
      ),
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [profileCard],
        ),
      ),
    );
  }
}
