import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../profile/commensys_avatar.dart';
import 'osm_avatar_pin.dart';

/// Enlarged circular avatar pin highlighting an active event participant on the map.
Widget buildParticipantAvatarCircleMarker({
  required String userId,
  required String displayName,
  required Color spectrumColor,
  MapAvatarInfo? avatar,
}) {
  return Semantics(
    container: true,
    label: 'Peserta Event: $displayName',
    excludeSemantics: true,
    child: Center(
      child: Container(
        key: Key('map_participant_avatar_$userId'),
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white,
          boxShadow: [
            BoxShadow(color: spectrumColor.withValues(alpha: 0.45), blurRadius: 8, offset: const Offset(0, 2)),
            const BoxShadow(color: Color(0x380A1938), blurRadius: 6, offset: Offset(0, 2)),
          ],
        ),
        child: CommensysAvatar(
          avatarData: avatar?.avatarData,
          identityKey: avatar?.identityKey ?? userId,
          avatarColorHex: avatar?.avatarColor,
          size: 46,
          borderWidth: 3.0,
          borderColor: spectrumColor,
        ),
      ),
    ),
  );
}

typedef MapParticipantPinData = ({
  LatLng point,
  String userId,
  String displayName,
  Color color,
  MapAvatarInfo? avatar,
});
