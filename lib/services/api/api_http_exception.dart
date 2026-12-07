import 'dart:async';

import 'package:http/http.dart' as http;

import 'platform/network_error_check.dart';

class ApiHttpException extends StateError {
  final int statusCode;
  final String responseBody;

  ApiHttpException({
    required this.statusCode,
    required this.responseBody,
  }) : super('Commencys API returned $statusCode: $responseBody');

  bool get isRetryable =>
      statusCode == 408 ||
      statusCode == 429 ||
      statusCode == 502 ||
      statusCode == 503 ||
      statusCode == 504;
}

bool isRetryableNetworkError(Object error) {
  if (error is ApiHttpException) return error.isRetryable;
  return isPlatformSocketOrTlsError(error) ||
      error is TimeoutException ||
      error is http.ClientException;
}
