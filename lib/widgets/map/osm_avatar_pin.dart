import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../theme/app_tokens.dart';
import '../alerts/lapis_legit_stripes.dart';
import '../profile/commensys_avatar.dart';

typedef MapAvatarInfo = ({String? avatarData, String? avatarColor, String identityKey});

/// Maps an incident to its canonical priority/status color (`Darurat`, `Moderate`, `Normal`, `Lainnya`, `Selesai`).
Color resolveAlertMarkerColor(Incident inc) {
  if (inc.status.trim().toLowerCase() == 'resolved') {
    return resolveLapisStripeColor('resolved');
  }
  return resolveLapisStripeColor(resolvePriorityStripeKey(inc.urgency));
}

/// Pure circular profile avatar marker indicating the signed-in user's origin/position.
Widget buildSelfAvatarCircleMarker({
  required String label,
  MapAvatarInfo? avatar,
}) {
  return Semantics(
    container: true,
    label: label,
    excludeSemantics: true,
    child: DecoratedBox(
      key: const Key('map_self_avatar_circle'),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 2)),
          BoxShadow(color: Color(0x400A1938), blurRadius: 8, offset: Offset(0, 3)),
        ],
      ),
      child: CommensysAvatar(
        avatarData: avatar?.avatarData,
        identityKey: avatar?.identityKey ?? 'self',
        avatarColorHex: avatar?.avatarColor,
        size: 36,
        borderWidth: 2.5,
        borderColor: Colors.white,
      ),
    ),
  );
}

/// Pure circular avatar marker for other online community peers on the map.
Widget buildPeerAvatarCircleMarker({
  required String username,
  required String label,
  MapAvatarInfo? avatar,
}) {
  return Semantics(
    container: true,
    label: label,
    excludeSemantics: true,
    child: DecoratedBox(
      key: Key('map_peer_avatar_$username'),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 1.5)),
        ],
      ),
      child: CommensysAvatar(
        avatarData: avatar?.avatarData,
        identityKey: avatar?.identityKey ?? username,
        avatarColorHex: avatar?.avatarColor,
        size: 30,
        borderWidth: 2,
        borderColor: const Color(0xFF10B981),
      ),
    ),
  );
}

/// Priority-colored event circle with overlapping poster avatar badge; enlarges prominently when focused.
Widget buildIncidentAlertWithPosterMarker({
  required Incident incident,
  MapAvatarInfo? posterAvatar,
  bool isFocused = false,
  VoidCallback? onTap,
}) {
  final markerColor = resolveAlertMarkerColor(incident);
  final posterId = (incident.reporterRef?.trim().isNotEmpty == true)
      ? incident.reporterRef!
      : incident.reporterName;
  final outerSize = isFocused ? 72.0 : 50.0, circleSize = isFocused ? 54.0 : 38.0;
  final iconSize = isFocused ? 27.0 : 19.0, badgeSize = isFocused ? 24.0 : 16.0;

  return Semantics(
    container: true,
    button: onTap != null,
    label: 'Insiden ${incident.title}',
    excludeSemantics: true,
    child: GestureDetector(
      key: Key('map_incident_marker_${incident.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: outerSize,
        height: outerSize,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Container(
              key: Key('map_incident_circle_${incident.id}'),
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: markerColor,
                border: Border.all(color: Colors.white, width: isFocused ? 3.2 : 2.0),
                boxShadow: [
                  const BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 2)),
                  BoxShadow(color: const Color(0x380A1938), blurRadius: isFocused ? 10 : 6, offset: const Offset(0, 2)),
                ],
              ),
              child: Icon(Icons.warning_amber_rounded, size: iconSize, color: Colors.white),
            ),
            Positioned(
              key: Key('map_incident_poster_avatar_${incident.id}'),
              right: 0,
              bottom: 0,
              child: CommensysAvatar(
                avatarData: posterAvatar?.avatarData,
                identityKey: posterAvatar?.identityKey ?? posterId,
                avatarColorHex: posterAvatar?.avatarColor,
                size: badgeSize,
                borderWidth: isFocused ? 2.0 : 1.5,
                borderColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
