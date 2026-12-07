import 'package:flutter/material.dart';

import '../../../services/api_client.dart';
import '../../../services/auth_session_service.dart';
import '../../../services/media_capture_service.dart';
import '../../../services/reporter_coherence_controller.dart';
import '../../auth/widgets/commensys_canvas_backdrop.dart';
import '../../profile/profile_motion.dart';
import '../sos_account_modal.dart';
import '../sos_settings_modal.dart';

class SosFullscreenOverlay extends StatelessWidget {
  final String activeOverlay;
  final bool fillPositioned;
  final bool? isNotificationOn, isSoundOn;
  final ValueChanged<bool>? onNotificationToggled, onSoundToggled;
  final VoidCallback onClose;
  final VoidCallback? onSignOut, onProfileSaved, onSwitchToSettings;
  final AuthSessionService? authSession;
  final ReporterCoherenceController? coherence;
  final ApiClient? api;
  final MediaCaptureService? mediaService;

  const SosFullscreenOverlay({
    super.key,
    required this.activeOverlay,
    this.isNotificationOn,
    this.isSoundOn,
    this.onNotificationToggled,
    this.onSoundToggled,
    required this.onClose,
    this.fillPositioned = true,
    this.onSignOut,
    this.authSession,
    this.coherence,
    this.api,
    this.mediaService,
    this.onProfileSaved,
    this.onSwitchToSettings,
  });

  @override
  Widget build(BuildContext context) {
    final isAccount = activeOverlay == 'account';
    final notifOn = isNotificationOn ?? isSoundOn ?? true;
    final content = SizedBox.expand(
      child: CommensysCanvasBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: SingleChildScrollView(
                  child: isAccount
                      ? SosAccountModal(onBack: onClose, onSignOut: onSignOut, onEditProfile: onSwitchToSettings, authSession: authSession, coherence: coherence)
                      : SosSettingsModal(
                          isNotificationOn: notifOn,
                          onNotificationToggled: (v) { onNotificationToggled?.call(v); onSoundToggled?.call(v); },
                          onBack: onClose, authSession: authSession, api: api, mediaService: mediaService,
                          onSignOut: onSignOut, onProfileSaved: onProfileSaved,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!fillPositioned) return content;
    return Positioned.fill(child: ProfileGenieReveal(child: content));
  }
}
