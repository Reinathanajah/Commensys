// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../app_error_logger.dart';
import 'social_link_validation.dart';

/// Opens a sanitized LinkedIn, Instagram, or Facebook profile URL in a new browser tab.
Future<bool> launchExternalSocialUrl(String platform, String? rawUrl) async {
  final safeUrl = canonicalSocialLaunchUrl(platform, rawUrl);
  if (safeUrl == null) return false;
  try {
    web.window.open(safeUrl, '_blank', 'noopener,noreferrer');
    return true;
  } on Object catch (err) {
    ignoreExpectedCleanup('SocialUrlLauncher.web', err);
    return false;
  }
}
