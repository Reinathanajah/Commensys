import 'package:flutter/material.dart';

import '../../profile/commensys_avatar.dart';

Widget buildSosAccountAvatar(
  String? avatarData, {
  String? identityKey,
  String? avatarColorHex,
}) {
  return CommensysAvatar(
    avatarData: avatarData,
    identityKey: identityKey,
    avatarColorHex: avatarColorHex,
    size: 76,
    borderWidth: 2.5,
    borderColor: Colors.white.withValues(alpha: 0.9),
  );
}
