import 'package:flutter/material.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker/image_picker.dart';

bool get needsDesktopCameraDelegateBridge => false;

Future<XFile?> pickDesktopCameraBridge(
  BuildContext context,
  Future<XFile?> Function(ImageSource source) pickWithSource, {
  bool video = false,
}) async => null;
