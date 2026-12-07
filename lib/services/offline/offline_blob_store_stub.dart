Future<Map<String, dynamic>> offloadLargePayloads(
  String key,
  Map<String, dynamic> payload,
) async => Map<String, dynamic>.from(payload);

Future<Map<String, dynamic>> hydrateLargePayloads(
  Map<String, dynamic> payload,
) async => Map<String, dynamic>.from(payload);

Future<void> deleteOffloadedBlobs(Map<String, dynamic> payload) async {}
