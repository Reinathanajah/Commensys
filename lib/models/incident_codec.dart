part of 'incident.dart';

List<String> _parseRefList(dynamic raw, [dynamic secondary]) {
  final out = <String>[];
  void addFrom(dynamic src) {
    if (src is! List) return;
    for (final item in src) {
      final val = item is Map ? (item['id'] ?? item['volunteer_ref'] ?? item['username'])?.toString() : item?.toString();
      if (val != null && val.trim().isNotEmpty && !out.contains(val.trim())) out.add(val.trim());
    }
  }
  addFrom(raw); addFrom(secondary);
  return out;
}

List<Map<String, dynamic>> _parseMediaList(dynamic raw) => raw is List
    ? raw.whereType<Map<dynamic, dynamic>>().map((m) => Map<String, dynamic>.from(m)).toList()
    : const [];

Map<String, dynamic> _incidentToMap(Incident i) => {
      'id': i.id, 'title': i.title, 'description': i.description, 'category': i.category,
      'urgency': i.urgency, 'status': i.status, 'latitude': i.latitude, 'longitude': i.longitude,
      'accuracy_m': i.accuracyM, 'location_name': i.locationName, 'location_source': i.locationSource,
      'created_at': i.createdAt.toIso8601String(), 'is_voice_note': i.isVoiceNote,
      'voice_duration': i.voiceDuration, 'voice_url': i.voiceUrl, 'voice_mime_type': i.voiceMimeType,
      'voice_transcript': i.voiceTranscript, 'photo_path': i.photoPath, 'photo_mime_type': i.photoMimeType,
      if (i.videoUrl != null) 'video_url': i.videoUrl, if (i.videoMimeType != null) 'video_mime_type': i.videoMimeType,
      if (i.mediaItems.isNotEmpty) 'media_items': i.mediaItems,
      'cluster_id': i.clusterId, 'deduplicated_into': i.deduplicatedInto, 'needs_review': i.needsReview,
      'reporter_name': i.reporterName, 'reporter_phone': i.reporterPhone, 'reporter_ref': i.reporterRef,
      'accepted_by': i.acceptedBy, 'accepted_volunteer_ids': i.acceptedVolunteers,
      'offered_to': i.offeredTo, 'offered_to_list': i.offeredVolunteers, 'idempotency_key': i.idempotencyKey,
      'stage_timestamps': i.stageTimestamps, 'pipeline_stages': i.pipelineStages, 'triage_status': i.triageStatus,
      'ai_category': i.aiCategory, 'ai_confidence': i.aiConfidence, 'ai_suggested_urgency': i.aiSuggestedUrgency,
      'ai_rationale': i.aiRationale, 'ai_model_version': i.aiModelVersion, 'ai_provider': i.aiProvider,
      'laya_advice': i.layaAdvice,
      if (i.surveyMatch != null) 'survey_match': i.surveyMatch,
      if (i.recommendedFlag != null) 'recommended': i.recommendedFlag,
      if (i.notificationCaptionText != null) 'notification_caption': i.notificationCaptionText,
      if (i.cardStripes.isNotEmpty) 'card_stripes': i.cardStripes,
      if (i.displayTime != null) 'display_time': i.displayTime,
      if (i.tzOffsetMinutes != null) 'tz_offset_minutes': i.tzOffsetMinutes,
    };

String? _optStr(dynamic v) => v == null ? null : (v is String ? v : v.toString());
num? _optNum(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);
bool? _optBool(dynamic v) => v is bool ? v : (v is num ? v != 0 : null);
String? _voiceDur(dynamic v) {
  if (v == null || v is bool) return null;
  if (v is num) return v.round() > 0 ? '${(v.round() ~/ 60).toString().padLeft(2, '0')}:${(v.round() % 60).toString().padLeft(2, '0')}' : null;
  final t = v.toString().trim();
  return (t.isEmpty || t == '0') ? null : t;
}

String _strOr(Map<String, dynamic> map, String key, String fallback) =>
    _optStr(map[key]) ?? fallback;

Map<String, dynamic>? _optMap(dynamic raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : null;

Map<String, String> _parseStageTimestamps(dynamic raw) => raw is Map
    ? Map<String, String>.from(raw.map((k, v) => MapEntry(k.toString(), v.toString())))
    : const {};

List<String> _parseStringList(dynamic raw) =>
    raw is List ? raw.map((e) => e.toString()).toList() : const [];

DateTime _parseIncidentDate(dynamic raw) =>
    raw != null ? (DateTime.tryParse(raw.toString()) ?? DateTime.now()) : DateTime.now();

({
  String? acceptedBy,
  List<String> acceptedList,
  String? offeredTo,
  List<String> offeredList,
}) _parseIncidentParticipants(Map<String, dynamic> map) {
  final acceptedBy = _optStr(map['accepted_by']);
  final acceptedList = _parseRefList(map['accepted_volunteer_ids'], map['accepted_volunteers']);
  if (acceptedBy != null && acceptedBy.isNotEmpty && !acceptedList.contains(acceptedBy)) {
    acceptedList.insert(0, acceptedBy);
  }
  final offeredTo = _optStr(map['offered_to']);
  final offeredList = _parseRefList(map['offered_to_list'], map['offers']);
  if (offeredTo != null && offeredTo.isNotEmpty && !offeredList.contains(offeredTo)) {
    offeredList.insert(0, offeredTo);
  }
  return (
    acceptedBy: acceptedBy,
    acceptedList: acceptedList,
    offeredTo: offeredTo,
    offeredList: offeredList,
  );
}

({
  bool isVoiceNote,
  String? voiceDuration,
  String? voiceUrl,
  String? voiceMimeType,
  String? voiceTranscript,
  String? photoPath,
  String? photoMimeType,
  String? videoUrl,
  String? videoMimeType,
  List<Map<String, dynamic>> mediaItems,
}) _parseIncidentMedia(Map<String, dynamic> map) {
  final mediaList = _parseMediaList(map['media_items']);
  final firstVideo = mediaList.where((m) => m['kind'] == 'video').firstOrNull;
  return (
    isVoiceNote: _optBool(map['is_voice_note']) ?? false,
    voiceDuration: _voiceDur(map['voice_duration']),
    voiceUrl: _optStr(map['voice_url']),
    voiceMimeType: _optStr(map['voice_mime_type']),
    voiceTranscript: _optStr(map['voice_transcript']),
    photoPath: _optStr(map['photo_url'] ?? map['photo_path']),
    photoMimeType: _optStr(map['photo_mime_type']),
    videoUrl: _optStr(map['video_url'] ?? firstVideo?['url']),
    videoMimeType: _optStr(map['video_mime_type'] ?? firstVideo?['mime_type']),
    mediaItems: mediaList,
  );
}

({
  String triageStatus,
  String? aiCategory,
  double? aiConfidence,
  String? aiSuggestedUrgency,
  String? aiRationale,
  String? aiModelVersion,
  String? aiProvider,
  Map<String, dynamic>? layaAdvice,
  Map<String, dynamic>? surveyMatch,
  bool? recommendedFlag,
  String? notificationCaptionText,
  List<String> cardStripes,
}) _parseIncidentAiFields(Map<String, dynamic> map) {
  final advice = _optMap(map['laya_advice']);
  return (
    triageStatus: _strOr(map, 'triage_status', 'pending'),
    aiCategory: _optStr(map['ai_category'] ?? advice?['category']),
    aiConfidence: (_optNum(map['ai_confidence']) ?? _optNum(advice?['confidence']))?.toDouble(),
    aiSuggestedUrgency: _optStr(map['ai_suggested_urgency'] ?? advice?['suggested_urgency']),
    aiRationale: _optStr(map['ai_rationale'] ?? advice?['rationale']),
    aiModelVersion: _optStr(map['ai_model_version'] ?? advice?['model_version']),
    aiProvider: _optStr(map['ai_provider'] ?? advice?['provider']),
    layaAdvice: advice,
    surveyMatch: _optMap(map['survey_match']),
    recommendedFlag: _optBool(map['recommended']),
    notificationCaptionText: _optStr(map['notification_caption']),
    cardStripes: _parseStringList(map['card_stripes']),
  );
}

Incident _incidentFromMap(Map<String, dynamic> map) {
  final rawId = _optStr(map['id'])?.trim();
  if (rawId == null || rawId.isEmpty) {
    throw const FormatException('Incident payload missing required id');
  }
  final rawTitle = _optStr(map['title'])?.trim();
  final lat = _optNum(map['latitude'] ?? map['approx_latitude']);
  final lng = _optNum(map['longitude'] ?? map['approx_longitude']);
  final parts = _parseIncidentParticipants(map);
  final media = _parseIncidentMedia(map);
  final ai = _parseIncidentAiFields(map);
  return Incident(
    id: rawId,
    title: (rawTitle != null && rawTitle.isNotEmpty) ? rawTitle : 'Laporan Insiden',
    description: _strOr(map, 'description', ''),
    category: _strOr(map, 'category', 'Medis'),
    urgency: _strOr(map, 'urgency', 'EMERGENCY'),
    status: _strOr(map, 'status', 'acknowledged'),
    latitude: lat?.toDouble() ?? 0.0,
    longitude: lng?.toDouble() ?? 0.0,
    accuracyM: _optNum(map['accuracy_m'])?.toDouble(),
    locationName: _strOr(map, 'location_name', 'Lokasi belum dikonfirmasi'),
    locationSource: _strOr(map, 'location_source', 'gps'),
    createdAt: _parseIncidentDate(map['created_at']),
    isVoiceNote: media.isVoiceNote,
    voiceDuration: media.voiceDuration,
    voiceUrl: media.voiceUrl,
    voiceMimeType: media.voiceMimeType,
    voiceTranscript: media.voiceTranscript,
    photoPath: media.photoPath,
    photoMimeType: media.photoMimeType,
    videoUrl: media.videoUrl,
    videoMimeType: media.videoMimeType,
    mediaItems: media.mediaItems,
    clusterId: _optStr(map['cluster_id']),
    deduplicatedInto: _optStr(map['deduplicated_into']),
    needsReview: _optBool(map['needs_review']) ?? false,
    reporterName: _strOr(map, 'reporter_name', 'pelapor'),
    reporterPhone: _strOr(map, 'reporter_phone', '-'),
    reporterRef: _optStr(map['reporter_ref']),
    acceptedBy: parts.acceptedBy,
    acceptedVolunteers: parts.acceptedList,
    offeredTo: parts.offeredTo,
    offeredVolunteers: parts.offeredList,
    idempotencyKey: _optStr(map['idempotency_key'] ?? map['_idempotency_key']),
    stageTimestamps: _parseStageTimestamps(map['stage_timestamps']),
    pipelineStages: _parseMediaList(map['pipeline_stages']),
    triageStatus: ai.triageStatus,
    aiCategory: ai.aiCategory,
    aiConfidence: ai.aiConfidence,
    aiSuggestedUrgency: ai.aiSuggestedUrgency,
    aiRationale: ai.aiRationale,
    aiModelVersion: ai.aiModelVersion,
    aiProvider: ai.aiProvider,
    layaAdvice: ai.layaAdvice,
    surveyMatch: ai.surveyMatch,
    recommendedFlag: ai.recommendedFlag,
    notificationCaptionText: ai.notificationCaptionText,
    cardStripes: ai.cardStripes,
    displayTime: _optStr(map['display_time']),
    tzOffsetMinutes: _optNum(map['tz_offset_minutes'])?.toInt(),
  );
}

Incident _incidentCopyWith(
  Incident i, {
  String? id, String? title, String? description, String? category, String? urgency, String? status,
  double? latitude, double? longitude, double? accuracyM, String? locationName, String? locationSource,
  DateTime? createdAt, bool? isVoiceNote, String? voiceDuration, String? voiceUrl, String? voiceMimeType,
  String? voiceTranscript, String? photoPath, String? photoMimeType, String? videoUrl, String? videoMimeType,
  List<Map<String, dynamic>>? mediaItems, String? clusterId, String? deduplicatedInto, bool? needsReview,
  String? reporterName, String? reporterPhone, String? reporterRef, String? acceptedBy, List<String>? acceptedVolunteers,
  String? offeredTo, List<String>? offeredVolunteers, String? idempotencyKey, Map<String, String>? stageTimestamps,
  List<Map<String, dynamic>>? pipelineStages, String? triageStatus, String? aiCategory, double? aiConfidence,
  String? aiSuggestedUrgency, String? aiRationale, String? aiModelVersion, String? aiProvider,
  Map<String, dynamic>? layaAdvice, Map<String, dynamic>? surveyMatch, bool? recommendedFlag,
  String? notificationCaptionText, List<String>? cardStripes, String? displayTime, int? tzOffsetMinutes,
  bool clearAcceptedBy = false, bool clearClusterId = false, bool clearDeduplicatedInto = false,
}) => Incident(
      id: id ?? i.id, title: title ?? i.title, description: description ?? i.description,
      category: category ?? i.category, urgency: urgency ?? i.urgency, status: status ?? i.status,
      latitude: latitude ?? i.latitude, longitude: longitude ?? i.longitude, accuracyM: accuracyM ?? i.accuracyM,
      locationName: locationName ?? i.locationName, locationSource: locationSource ?? i.locationSource,
      createdAt: createdAt ?? i.createdAt, isVoiceNote: isVoiceNote ?? i.isVoiceNote,
      voiceDuration: voiceDuration ?? i.voiceDuration, voiceUrl: voiceUrl ?? i.voiceUrl,
      voiceMimeType: voiceMimeType ?? i.voiceMimeType, voiceTranscript: voiceTranscript ?? i.voiceTranscript,
      photoPath: photoPath ?? i.photoPath, photoMimeType: photoMimeType ?? i.photoMimeType,
      videoUrl: videoUrl ?? i.videoUrl, videoMimeType: videoMimeType ?? i.videoMimeType,
      mediaItems: mediaItems ?? i.mediaItems,
      clusterId: clearClusterId ? null : (clusterId ?? i.clusterId),
      deduplicatedInto: clearDeduplicatedInto ? null : (deduplicatedInto ?? i.deduplicatedInto),
      needsReview: needsReview ?? i.needsReview, reporterName: reporterName ?? i.reporterName,
      reporterPhone: reporterPhone ?? i.reporterPhone, reporterRef: reporterRef ?? i.reporterRef,
      acceptedBy: clearAcceptedBy ? null : (acceptedBy ?? i.acceptedBy),
      acceptedVolunteers: acceptedVolunteers ?? i.acceptedVolunteers, offeredTo: offeredTo ?? i.offeredTo,
      offeredVolunteers: offeredVolunteers ?? i.offeredVolunteers, idempotencyKey: idempotencyKey ?? i.idempotencyKey,
      stageTimestamps: stageTimestamps ?? i.stageTimestamps, pipelineStages: pipelineStages ?? i.pipelineStages,
      triageStatus: triageStatus ?? i.triageStatus, aiCategory: aiCategory ?? i.aiCategory,
      aiConfidence: aiConfidence ?? i.aiConfidence, aiSuggestedUrgency: aiSuggestedUrgency ?? i.aiSuggestedUrgency,
      aiRationale: aiRationale ?? i.aiRationale, aiModelVersion: aiModelVersion ?? i.aiModelVersion,
      aiProvider: aiProvider ?? i.aiProvider, layaAdvice: layaAdvice ?? i.layaAdvice, surveyMatch: surveyMatch ?? i.surveyMatch,
      recommendedFlag: recommendedFlag ?? i.recommendedFlag, notificationCaptionText: notificationCaptionText ?? i.notificationCaptionText,
      cardStripes: cardStripes ?? i.cardStripes, displayTime: displayTime ?? i.displayTime, tzOffsetMinutes: tzOffsetMinutes ?? i.tzOffsetMinutes,
    );
