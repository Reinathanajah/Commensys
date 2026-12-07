import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../services/media_capture_service.dart';
import '../../widgets/profile/profile_motion.dart';
import '../../widgets/sos/overlays/sos_fullscreen_overlay.dart';
import '../sos/sos_controller_helpers.dart';

Future<void> showSettingsProfileEditorDialog(
  BuildContext context, {
  required AuthSessionService? authSession,
  required ApiClient? api,
  MediaCaptureService? mediaService,
  VoidCallback? onSignedOut,
}) {
  return showProfileGenieDialog<void>(
    context,
    barrierLabel: 'Edit Profil',
    builder: (_) => _SettingsProfileOverlayHost(
      authSession: authSession,
      api: api,
      mediaService: mediaService,
      onSignedOut: onSignedOut,
    ),
  );
}

class _SettingsProfileOverlayHost extends StatefulWidget {
  final AuthSessionService? authSession;
  final ApiClient? api;
  final MediaCaptureService? mediaService;
  final VoidCallback? onSignedOut;

  const _SettingsProfileOverlayHost({
    required this.authSession,
    required this.api,
    required this.mediaService,
    required this.onSignedOut,
  });

  @override
  State<_SettingsProfileOverlayHost> createState() => _SettingsProfileOverlayHostState();
}

class _SettingsProfileOverlayHostState extends State<_SettingsProfileOverlayHost> {
  bool _notificationsOn = true;

  @override
  void initState() {
    super.initState();
    readSosDevicePrefs().then((prefs) {
      if (mounted) {
        setState(() => _notificationsOn = prefs.notificationEnabled);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          SosFullscreenOverlay(
            activeOverlay: 'settings',
            isNotificationOn: _notificationsOn,
            onNotificationToggled: (v) async {
              setState(() => _notificationsOn = v);
              await saveSosDevicePref(sosPrefNotificationKey, v);
            },
            onClose: () => Navigator.of(context).pop(),
            authSession: widget.authSession,
            api: widget.api,
            mediaService: widget.mediaService,
            onSignOut: widget.onSignedOut,
          ),
        ],
      ),
    );
  }
}
