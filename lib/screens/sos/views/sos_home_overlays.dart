import 'package:flutter/material.dart';

import '../../../services/audio/incident_audio_player_service.dart';
import '../../../services/media/media_capture_controller.dart';
import '../../../widgets/profile/profile_motion.dart';
import '../../../widgets/sos/overlays/sos_countdown_overlay.dart';
import '../../../widgets/sos/overlays/sos_fullscreen_overlay.dart';
import '../sos_screen_controller.dart';

class SosHomeOverlays extends StatelessWidget {
  final SosScreenController controller;
  final MediaCaptureService? mediaService;
  final IncidentAudioPlayerService? audioPlayer;
  final VoidCallback? onSignOut;

  const SosHomeOverlays({
    super.key,
    required this.controller,
    required this.mediaService,
    required this.audioPlayer,
    required this.onSignOut,
  });

  @override
  Widget build(BuildContext context) {
    final live = controller.liveLocation;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Stack(
      children: [
        if (controller.reporterMode == 'countdown')
          Positioned.fill(child: SosCountdownOverlay(countdownSeconds: controller.countdownSeconds, onAbort: controller.abortCountdown)),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: controller.activeBgOverlay == null,
            child: ExcludeSemantics(
              excluding: controller.activeBgOverlay == null,
              child: AnimatedSwitcher(
                duration: disableAnim ? Duration.zero : kProfileGenieDuration,
                transitionBuilder: (child, anim) => buildProfileGenieTransition(context, anim, child),
                child: controller.activeBgOverlay == null
                    ? const SizedBox.shrink()
                    : SosFullscreenOverlay(
                        key: ValueKey<String>(controller.activeBgOverlay!),
                        activeOverlay: controller.activeBgOverlay!,
                        fillPositioned: false,
                        isNotificationOn: controller.isNotificationOn,
                        onNotificationToggled: controller.setNotificationEnabled,
                        onClose: () => controller.mutate(() => controller.activeBgOverlay = null),
                        onSwitchToSettings: () => controller.mutate(() => controller.activeBgOverlay = 'setting'),
                        authSession: controller.authSession,
                        coherence: controller.coherence,
                        api: controller.api,
                        mediaService: mediaService,
                        onProfileSaved: () => controller.mutate(() {}),
                        onSignOut: onSignOut == null ? null : () { live?.stopPolling(); onSignOut!.call(); },
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
