import 'dart:io';

import 'package:flutter/material.dart';

Widget buildFilePhotoPreview(String photoPath) {
  final file = File(photoPath);
  if (!file.existsSync()) {
    return Container(color: const Color(0xFFE2E8F0));
  }
  return Image.file(
    file,
    width: double.infinity,
    fit: BoxFit.cover,
    errorBuilder: (_, __, ___) => Container(color: const Color(0xFFE2E8F0)),
  );
}
