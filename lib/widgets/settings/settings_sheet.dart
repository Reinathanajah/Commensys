import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../services/coherence/event_notification_dispatcher.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import '../profile/profile_motion.dart';
import 'settings_sheet_rows.dart';

class SettingsSheet extends StatefulWidget {
  final bool isSoundOn;
  final ValueChanged<bool> onSoundChanged;
  final AuthSessionService? authSession;
  final ApiClient? apiClient;

  const SettingsSheet({
    super.key,
    required this.isSoundOn,
    required this.onSoundChanged,
    this.authSession,
    this.apiClient,
  });

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late bool _sound = widget.isSoundOn;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: CommensysCanvasBackdrop(
        child: Material(
          type: MaterialType.transparency,
          child: ProfileGenieReveal(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('Pengaturan & Profil Pengguna', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 14),
                  SettingsSheetProfileCard(authSession: widget.authSession),
                  const SizedBox(height: 14),
                  SettingsSheetToggles(
                    sound: _sound,
                    onSoundChanged: (val) {
                      setState(() => _sound = val);
                      AppNotificationPreferences.enabled.value = val;
                      widget.onSoundChanged(val);
                    },
                    authSession: widget.authSession,
                    apiClient: widget.apiClient,
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
