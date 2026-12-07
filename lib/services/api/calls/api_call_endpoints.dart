part of '../../api_client.dart';

extension ApiCallEndpoints on ApiClient {
  Future<Map<String, dynamic>> fetchWebRtcIceConfig({
    required String authorizationHeader,
  }) {
    return _getMap('/api/calls/ice-config', authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> fetchEventParticipants({
    required String eventId,
    required String authorizationHeader,
  }) {
    return _getMap(
      '/api/incidents/$eventId/participants',
      authorizationHeader: authorizationHeader,
    );
  }

  Future<Map<String, dynamic>> pollCallSignals({
    int afterMs = 0,
    required String authorizationHeader,
  }) {
    final suffix = afterMs > 0 ? '?after_ms=$afterMs' : '';
    return _getMap('/api/calls/signals$suffix', authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> clearCallSignals({
    String? callId,
    required String authorizationHeader,
  }) {
    final suffix = (callId != null && callId.isNotEmpty)
        ? '?call_id=${Uri.encodeQueryComponent(callId)}'
        : '';
    return _deleteMap('/api/calls/signals$suffix', authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> sendCallSignal({
    required String eventId,
    required String targetUserId,
    required String signalType,
    required String callId,
    required String nonce,
    String mediaType = 'voice',
    Map<String, dynamic> payload = const <String, dynamic>{},
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/events/$eventId/calls/$targetUserId/signal',
      authorizationHeader: authorizationHeader,
      body: {
        'signalType': signalType,
        'callId': callId,
        'nonce': nonce,
        'mediaType': mediaType,
        'payload': payload,
      },
    );
  }

  Future<Map<String, dynamic>> updateCallSessionMedia({
    required String sessionId,
    required String mediaType,
    required String authorizationHeader,
  }) {
    return _patchMap(
      '/api/calls/sessions/$sessionId/media',
      authorizationHeader: authorizationHeader,
      body: {'mediaType': mediaType},
    );
  }

  Future<Map<String, dynamic>> addEventGroupCallParticipant({
    required String eventId,
    required String callId,
    required String targetUserId,
    String? mediaType,
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/events/$eventId/calls/group/add',
      authorizationHeader: authorizationHeader,
      body: {
        'callId': callId,
        'targetUserId': targetUserId,
        if (mediaType != null && mediaType.isNotEmpty) 'mediaType': mediaType,
      },
    );
  }

  Future<Map<String, dynamic>> joinEventGroupCall({
    required String eventId,
    required String groupSessionId,
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/events/$eventId/calls/group/join',
      authorizationHeader: authorizationHeader,
      body: {'groupSessionId': groupSessionId},
    );
  }

  Future<Map<String, dynamic>> leaveEventGroupCall({
    required String eventId,
    required String groupSessionId,
    String reason = 'left',
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/events/$eventId/calls/group/leave',
      authorizationHeader: authorizationHeader,
      body: {'groupSessionId': groupSessionId, 'reason': reason},
    );
  }
}
