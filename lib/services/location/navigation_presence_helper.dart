import 'package:latlong2/latlong.dart';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../osrm/osrm_route_service.dart';
import 'device_identity_helper.dart';

Future<DateTime?> uploadNavigationPresenceIfDue({
  required OsrmRouteService routeService,
  required LatLng origin,
  required String? incidentId,
  required String locationSource,
  required DateTime? lastUploadedAt,
  required Duration cooldown,
}) async {
  final auth = routeService.authSession?.currentSession?.authorizationHeader;
  if (auth == null || auth.isEmpty) return lastUploadedAt;
  final now = DateTime.now();
  if (lastUploadedAt != null && now.difference(lastUploadedAt) < cooldown) {
    return lastUploadedAt;
  }
  try {
    final id = DeviceIdentityHelper.currentSync();
    await routeService.api.updatePresenceLocation(
      latitude: origin.latitude,
      longitude: origin.longitude,
      locationSource: locationSource,
      incidentId: incidentId,
      clientSurface: id.clientSurface,
      deviceId: id.deviceId,
      devicePlatform: id.devicePlatform,
      authorizationHeader: auth,
    );
    return now;
  } on ApiHttpException catch (error) {
    recordHandledError('NavigationPresence', error);
    return lastUploadedAt;
  } on Exception catch (error) {
    recordHandledError('NavigationPresence', error);
    return lastUploadedAt;
  }
}
