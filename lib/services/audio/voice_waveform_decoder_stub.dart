import 'dart:typed_data';

/// Stubbed native/VM PCM decoder returning null so byte-frame envelope extraction is used on non-web targets.
Future<List<double>?> decodeWebAudioPcmBars(Uint8List bytes, {int barCount = 48}) async => null;
