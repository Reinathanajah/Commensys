import 'package:flutter/material.dart';

import '../../services/media/avatar_crop_processor.dart';

/// Circular user avatar showing validated raster upload or deterministic/overridden circle + silhouette.
class CommensysAvatar extends StatelessWidget {
  final String? avatarData;
  final String? identityKey;
  final String? avatarColorHex;
  final double size;
  final double borderWidth;
  final Color? borderColor;
  final Color? backgroundColor;
  final Color? iconColor;

  const CommensysAvatar({
    super.key,
    required this.avatarData,
    this.identityKey,
    this.avatarColorHex,
    this.size = 58,
    this.borderWidth = 2,
    this.borderColor,
    this.backgroundColor,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final isCommenminLogo = avatarData == 'asset:logo_gambar' ||
        (avatarData ?? '').startsWith('/assets/Logo_Gambar') ||
        (identityKey ?? '').toLowerCase().startsWith('usr_adm');
    final bg = isCommenminLogo
        ? const Color(0xFF0B1E3D)
        : (backgroundColor ?? resolveDefaultAvatarColor(identityKey, hexOverride: avatarColorHex));
    final fgIcon = iconColor ?? Colors.white;
    final bytes = isCommenminLogo ? null : decodeBase64AvatarUri(avatarData);
    final ringColor = borderColor ?? Colors.white.withValues(alpha: 0.85);

    Widget fallback() => Container(
      width: size,
      height: size,
      color: bg,
      alignment: Alignment.center,
      child: Icon(isCommenminLogo ? Icons.shield_rounded : Icons.person_rounded, size: size * 0.54, color: fgIcon),
    );

    final inner = isCommenminLogo
        ? Container(
            width: size,
            height: size,
            color: bg,
            padding: EdgeInsets.all(size * 0.12),
            child: Image.asset(
              'assets/images/Logo_Gambar_crop.png',
              width: size,
              height: size,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => fallback(),
            ),
          )
        : (bytes != null
            ? Image.memory(
                bytes,
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => fallback(),
              )
            : fallback());

    return Container(
      width: size + borderWidth * 2,
      height: size + borderWidth * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bg,
        border: borderWidth > 0 ? Border.all(color: ringColor, width: borderWidth) : null,
      ),
      child: ClipOval(child: inner),
    );
  }
}
