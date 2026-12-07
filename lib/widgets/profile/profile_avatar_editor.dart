import 'package:flutter/material.dart';

import '../../services/media/avatar_crop_processor.dart';
import '../../theme/app_tokens.dart';
import 'profile_motion.dart';

/// Centered avatar preview ring with tap-to-crop camera badge and inline crop/replace/clear controls.
class ProfileAvatarEditor extends StatelessWidget {
  final String? avatarData, username, identityKey, avatarColorHex;
  final VoidCallback onPickAvatar, onClearAvatar;
  final VoidCallback? onCropExistingAvatar;

  const ProfileAvatarEditor({
    super.key,
    required this.avatarData,
    this.username,
    this.identityKey,
    this.avatarColorHex,
    required this.onPickAvatar,
    required this.onClearAvatar,
    this.onCropExistingAvatar,
  });

  Widget _actionPill({
    Key? buttonKey,
    required String label,
    required IconData icon,
    required Color fill,
    required VoidCallback onTap,
  }) => ProfilePressFeedback(
    child: Material(
      color: fill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: Colors.white),
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final bytes = decodeBase64AvatarUri(avatarData);
    final hasCustom = bytes != null;
    final avatarBg = resolveDefaultAvatarColor(identityKey ?? username, hexOverride: avatarColorHex);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Semantics(
                button: true,
                label: 'Pilih foto profil',
                child: ProfilePressFeedback(
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: onPickAvatar,
                      borderRadius: BorderRadius.circular(44),
                      child: Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: avatarBg,
                          boxShadow: const [BoxShadow(color: Color(0x280A1938), blurRadius: 12, offset: Offset(0, 4))],
                        ),
                        child: ClipOval(
                          child: bytes != null
                              ? Image.memory(bytes, width: 76, height: 76, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.person_rounded, size: 40, color: Colors.white)))
                              : const Center(child: Icon(Icons.person_rounded, size: 40, color: Colors.white)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: -7,
                bottom: -7,
                child: Semantics(
                  button: true,
                  label: hasCustom ? 'Hapus foto profil' : 'Pilih foto profil',
                  child: ProfilePressFeedback(
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        key: Key(hasCustom ? 'edit_profile_clear_avatar_btn' : 'edit_profile_pick_avatar_btn'),
                        onTap: hasCustom ? onClearAvatar : onPickAvatar,
                        borderRadius: BorderRadius.circular(22),
                        child: Padding(
                          padding: const EdgeInsets.all(7),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: hasCustom ? AppTokens.p1Fill : AppTokens.royalBlueAccent),
                            child: Icon(hasCustom ? Icons.delete_rounded : Icons.photo_camera_rounded, size: 15, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (hasCustom) ...[
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                if (onCropExistingAvatar != null)
                  _actionPill(buttonKey: const Key('edit_profile_crop_existing_btn'), label: 'Crop', icon: Icons.crop_rounded, fill: AppTokens.royalBlueAccent, onTap: onCropExistingAvatar!),
                _actionPill(buttonKey: const Key('edit_profile_pick_new_btn'), label: 'Ganti', icon: Icons.photo_camera_rounded, fill: AppTokens.navyCanvasMid, onTap: onPickAvatar),
                _actionPill(label: 'Hapus', icon: Icons.delete_rounded, fill: AppTokens.p1Fill, onTap: onClearAvatar),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
