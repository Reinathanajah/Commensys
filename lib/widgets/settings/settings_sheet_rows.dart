import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';
import '../profile/profile_ui_kit.dart';

class SettingsSheetProfileCard extends StatelessWidget {
  final AuthSessionService? authSession;
  const SettingsSheetProfileCard({super.key, this.authSession});

  @override
  Widget build(BuildContext context) {
    final session = authSession?.currentSession;
    final idKey = (session?.userId ?? '').isNotEmpty ? session!.userId : session?.username;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppTokens.navyCanvasMid, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          CommensysAvatar(avatarData: session?.avatarData, identityKey: idKey, avatarColorHex: session?.avatarColor, size: 46, borderWidth: 2, borderColor: Colors.white),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(session?.displayName ?? 'Warga Siaga', style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14.5)),
                const SizedBox(height: 2),
                Text(
                  '${session?.profession ?? 'Siaga'} - ${session?.email ?? 'Belum tercantum'}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFE2E8F0), fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsSheetToggles extends StatelessWidget {
  final bool sound;
  final ValueChanged<bool> onSoundChanged;
  final AuthSessionService? authSession;
  final ApiClient? apiClient;

  const SettingsSheetToggles({
    super.key,
    required this.sound,
    required this.onSoundChanged,
    this.authSession,
    this.apiClient,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          secondary: const ProfileSolidIconBadge(icon: Icons.notifications_rounded, tileColor: AppTokens.royalBlueAccent, size: 34, iconSize: 18),
          title: const Text('Notification', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
          subtitle: const Text('Notifikasi event untuk Anda', style: TextStyle(fontFamily: 'Arial', color: Color(0xFFE2E8F0), fontSize: 11.5)),
          value: sound,
          activeThumbColor: AppTokens.navyCanvasTop,
          activeTrackColor: const Color(0xFFBFDBFE),
          inactiveThumbColor: Colors.white,
          inactiveTrackColor: const Color(0xFF64748B),
          trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppTokens.navyCanvasMid : const Color(0xFF475569)),
          contentPadding: EdgeInsets.zero,
          onChanged: onSoundChanged,
        ),
      ],
    );
  }
}
