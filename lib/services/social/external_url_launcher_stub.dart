import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../app_error_logger.dart';
import 'social_link_validation.dart';

const MethodChannel _socialLaunchChannel = MethodChannel('com.commencys.app/phone');

/// Opens a sanitized LinkedIn, Instagram, or Facebook profile URL via Android Intent.
Future<bool> launchExternalSocialUrl(String platform, String? rawUrl) async {
  final safeUrl = canonicalSocialLaunchUrl(platform, rawUrl);
  if (safeUrl == null) return false;
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    final opened = await _socialLaunchChannel.invokeMethod<bool>('openUrl', {'url': safeUrl});
    return opened == true;
  } on MissingPluginException catch (err) {
    ignoreExpectedCleanup('SocialUrlLauncher.android', err);
    return false;
  } on PlatformException catch (err) {
    ignoreExpectedCleanup('SocialUrlLauncher.android', err);
    return false;
  }
}
