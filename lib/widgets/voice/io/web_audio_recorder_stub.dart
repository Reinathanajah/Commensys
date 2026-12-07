import 'dart:typed_data';

class WebCleanAudioResult {
  final Uint8List bytes;
  final String mimeType;
  const WebCleanAudioResult(this.bytes, this.mimeType);
}

class WebCleanAudioRecorder {
  static void primeAudioContext() {}
  bool get isAvailable => false;
  String get activeMimeType => 'audio/webm';
  List<double>? get latestPcmTrace => null;
  Future<bool> hasPermission() async => false;
  Future<String?> start() async => 'Web audio recorder tidak tersedia pada platform ini.';
  Future<bool> isRecording() async => false;
  Future<bool> isPaused() async => false;
  Future<void> pause() async {}
  Future<void> resume() async {}
  Future<double?> sampleAmplitudeNormalized() async => null;
  Future<WebCleanAudioResult?> stop() async => null;
  Future<void> cancel() async {}
  Future<void> dispose() async {}
}
