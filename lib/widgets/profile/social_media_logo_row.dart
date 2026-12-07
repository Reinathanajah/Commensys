import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/social/external_url_launcher.dart';
import '../../services/social/social_link_validation.dart';

typedef SocialUrlOpener = Future<bool> Function(String platform, String url);

/// Row of 3 official cropped social brand logos (LinkedIn, Instagram, Facebook).
/// Unlinked platforms stay greyscale and untappable; linked platforms render in original brand color and open externally.
class SocialMediaLogoRow extends StatelessWidget {
  final String? linkedin;
  final String? instagram;
  final String? facebook;
  final double iconSize;
  final double spacing;
  final MainAxisAlignment alignment;
  final bool onDarkBackground;
  final SocialUrlOpener? onOpenUrl;

  const SocialMediaLogoRow({
    super.key,
    this.linkedin,
    this.instagram,
    this.facebook,
    this.iconSize = 26,
    this.spacing = 12,
    this.alignment = MainAxisAlignment.center,
    this.onDarkBackground = false,
    this.onOpenUrl,
  });

  static const ColorFilter _greyscaleFilter = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  Widget _buildLogoItem({
    required String platformKey,
    required String label,
    required String assetPath,
    required String? rawValue,
  }) {
    final safeUrl = canonicalSocialLaunchUrl(platformKey, rawValue);
    final isLinked = safeUrl != null;
    final img = Image.asset(
      assetPath,
      width: iconSize,
      height: iconSize,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: label,
    );
    final visual = isLinked
        ? img
        : Opacity(
            opacity: onDarkBackground ? 0.52 : 0.45,
            child: ColorFiltered(colorFilter: _greyscaleFilter, child: img),
          );

    if (!isLinked) {
      return Semantics(
        key: Key('social_logo_${platformKey}_inactive'),
        label: '$label belum ditautkan',
        enabled: false,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(child: visual),
        ),
      );
    }

    return Tooltip(
      message: 'Buka profil $label',
      child: Semantics(
        key: Key('social_logo_${platformKey}_active'),
        button: true,
        label: 'Buka profil $label',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: Key('social_logo_btn_$platformKey'),
            onTap: () {
              final opener = onOpenUrl;
              if (opener != null) {
                unawaited(opener(platformKey, safeUrl));
              } else {
                unawaited(launchExternalSocialUrl(platformKey, safeUrl));
              }
            },
            customBorder: const CircleBorder(),
            hoverColor: onDarkBackground ? const Color(0x1EFFFFFF) : const Color(0x140E295E),
            splashColor: onDarkBackground ? const Color(0x2EFFFFFF) : const Color(0x1F0E295E),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(child: visual),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wrapAlign = alignment == MainAxisAlignment.start
        ? WrapAlignment.start
        : (alignment == MainAxisAlignment.end ? WrapAlignment.end : WrapAlignment.center);
    return Wrap(
      key: const Key('social_media_logo_row'),
      alignment: wrapAlign,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: spacing,
      runSpacing: 4,
      children: [
        _buildLogoItem(
          platformKey: 'linkedin',
          label: 'LinkedIn',
          assetPath: 'assets/images/social_linkedin.png',
          rawValue: linkedin,
        ),
        _buildLogoItem(
          platformKey: 'instagram',
          label: 'Instagram',
          assetPath: 'assets/images/social_instagram.png',
          rawValue: instagram,
        ),
        _buildLogoItem(
          platformKey: 'facebook',
          label: 'Facebook',
          assetPath: 'assets/images/social_facebook.png',
          rawValue: facebook,
        ),
      ],
    );
  }
}
