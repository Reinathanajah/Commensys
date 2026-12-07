import 'dart:io';

import '../../../services/app_error_logger.dart';

String buildTempAudioPath(String fileName) =>
    '${Directory.systemTemp.path}${Platform.pathSeparator}$fileName';

Future<void> deleteTempAudioFile(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } on FileSystemException catch (err) {
    ignoreExpectedCleanup('voice.delete_temp_audio', err);
  }
}
