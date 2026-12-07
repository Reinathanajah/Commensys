import 'ticket_id_formatter.dart';

part 'incident_codec.dart';

class Incident {
  final String id;
  final String title;
  final String description;
  String category;
  String urgency;
  String status;
  final double latitude;
  final double longitude;
  final double? accuracyM;
  final String locationName;
  final String locationSource;
  final DateTime createdAt;
  final bool isVoiceNote;
  final String? voiceDuration;
  final String? voiceUrl;
  final String? voiceMimeType;
  final String? voiceTranscript;
  final String? photoPath;
  final String? photoMimeType;
  final String? videoUrl;
  final String? videoMimeType;
  final List<Map<String, dynamic>> mediaItems;
  String? clusterId;
  final String? deduplicatedInto;
  bool needsReview;
  final String reporterName;
  final String reporterPhone;
  final String? reporterRef;
  final String? acceptedBy;
  final List<String> acceptedVolunteers;
  final String? offeredTo;
  final List<String> offeredVolunteers;
  final String? idempotencyKey;
  final Map<String, String> stageTimestamps;
  final List<Map<String, dynamic>> pipelineStages;
  final String triageStatus;
  final String? aiCategory;
  final double? aiConfidence;
  final String? aiSuggestedUrgency;
  final String? aiRationale;
  final String? aiModelVersion;
  final String? aiProvider;
  final Map<String, dynamic>? layaAdvice;
  final Map<String, dynamic>? surveyMatch;
  final bool? recommendedFlag;
  final String? notificationCaptionText;
  final List<String> cardStripes;
  final String? displayTime;
  final int? tzOffsetMinutes;

  Incident({
    required this.id, required this.title, required this.description,
    required this.category, required this.urgency, required this.status,
    required this.latitude, required this.longitude, this.accuracyM,
    this.locationName = 'Lokasi Terdeteksi', this.locationSource = 'gps',
    required this.createdAt, this.isVoiceNote = false, this.voiceDuration,
    this.voiceUrl, this.voiceMimeType, this.voiceTranscript, String? photoPath, String? photoUrl,
    this.photoMimeType, this.videoUrl, this.videoMimeType, this.mediaItems = const [],
    this.clusterId, this.deduplicatedInto, this.needsReview = false,
    this.reporterName = 'pelapor', this.reporterPhone = '-', this.reporterRef,
    this.acceptedBy, this.acceptedVolunteers = const [],
    this.offeredTo, this.offeredVolunteers = const [], this.idempotencyKey,
    this.stageTimestamps = const {}, this.pipelineStages = const [],
    this.triageStatus = 'pending', this.aiCategory, this.aiConfidence,
    this.aiSuggestedUrgency, this.aiRationale, this.aiModelVersion,
    this.aiProvider, this.layaAdvice, this.surveyMatch,
    this.recommendedFlag, this.notificationCaptionText, this.cardStripes = const [],
    this.displayTime, this.tzOffsetMinutes,
  }) : photoPath = photoPath ?? photoUrl;

  String? get photoUrl => photoPath;
  bool get hasVideo => (videoUrl ?? '').isNotEmpty || mediaItems.any((m) => m['kind'] == 'video');
  List<Map<String, dynamic>> get resolvedMediaItems => mediaItems.isNotEmpty
      ? mediaItems
      : [
          if ((photoUrl ?? '').isNotEmpty) {'kind': 'photo', 'url': photoUrl, if (photoMimeType != null) 'mime_type': photoMimeType},
          if ((videoUrl ?? '').isNotEmpty && videoUrl != photoUrl) {'kind': 'video', 'url': videoUrl, if (videoMimeType != null) 'mime_type': videoMimeType},
        ];
  String get formattedTicketCode => formatNormalizedTicketCode(id, category: category, displayName: reporterName);
  String get formattedTicketId => '#$formattedTicketCode';
  double get surveyMatchScore => (surveyMatch?['score'] as num?)?.toDouble() ?? 0.0;
  bool get isExcludedByPreference => surveyMatch?['excluded_by_preference'] == true;
  bool get isRecommended =>
      recommendedFlag ??
      ((surveyMatch?['recommended'] as bool?) ?? (surveyMatch != null && !isExcludedByPreference && surveyMatchScore >= 0.28));
  String get recommendationTier =>
      (surveyMatch?['recommendation_tier'] as String?) ?? (isRecommended ? 'recommended' : 'unrelated');
  String? get notificationCaption => notificationCaptionText ?? (surveyMatch?['notification_caption'] as String?);

  bool get isPipelineConfirmedByBackend =>
      status == 'broadcast' ||
      status == 'offered' ||
      status == 'accepted' ||
      status == 'resolved' ||
      stageTimestamps.containsKey('broadcast') ||
      stageTimestamps.containsKey('offered') ||
      stageTimestamps.containsKey('accepted') ||
      stageTimestamps.containsKey('resolved');

  Map<String, dynamic> toMap() => _incidentToMap(this);

  factory Incident.fromMap(Map<String, dynamic> map) => _incidentFromMap(map);

  Incident copyWith({
    String? id, String? title, String? description, String? category,
    String? urgency, String? status, double? latitude, double? longitude,
    double? accuracyM, String? locationName, String? locationSource,
    DateTime? createdAt, bool? isVoiceNote, String? voiceDuration,
    String? voiceUrl, String? voiceMimeType, String? voiceTranscript, String? photoPath, String? videoUrl, List<Map<String, dynamic>>? mediaItems,
    String? clusterId, String? deduplicatedInto, bool? needsReview, String? reporterName,
    String? reporterPhone, String? acceptedBy, List<String>? acceptedVolunteers,
    String? offeredTo, List<String>? offeredVolunteers, String? idempotencyKey,
    Map<String, String>? stageTimestamps, List<Map<String, dynamic>>? pipelineStages,
    String? triageStatus, String? aiCategory, double? aiConfidence,
    String? aiSuggestedUrgency, String? aiRationale, String? aiModelVersion,
    String? aiProvider, Map<String, dynamic>? layaAdvice, Map<String, dynamic>? surveyMatch,
    bool? recommendedFlag, String? notificationCaptionText, List<String>? cardStripes,
    String? displayTime, int? tzOffsetMinutes, bool clearAcceptedBy = false,
    bool clearClusterId = false, bool clearDeduplicatedInto = false,
  }) => _incidentCopyWith(
        this,
        id: id, title: title, description: description, category: category,
        urgency: urgency, status: status, latitude: latitude,
        longitude: longitude, accuracyM: accuracyM, locationName: locationName,
        locationSource: locationSource, createdAt: createdAt,
        isVoiceNote: isVoiceNote, voiceDuration: voiceDuration,
        voiceUrl: voiceUrl, voiceMimeType: voiceMimeType, voiceTranscript: voiceTranscript, photoPath: photoPath, videoUrl: videoUrl, mediaItems: mediaItems,
        clusterId: clusterId, deduplicatedInto: deduplicatedInto, needsReview: needsReview,
        reporterName: reporterName, reporterPhone: reporterPhone,
        acceptedBy: acceptedBy, acceptedVolunteers: acceptedVolunteers,
        offeredTo: offeredTo, offeredVolunteers: offeredVolunteers,
        idempotencyKey: idempotencyKey, stageTimestamps: stageTimestamps,
        pipelineStages: pipelineStages, triageStatus: triageStatus,
        aiCategory: aiCategory, aiConfidence: aiConfidence,
        aiSuggestedUrgency: aiSuggestedUrgency, aiRationale: aiRationale,
        aiModelVersion: aiModelVersion, aiProvider: aiProvider, layaAdvice: layaAdvice, surveyMatch: surveyMatch,
        recommendedFlag: recommendedFlag, notificationCaptionText: notificationCaptionText, cardStripes: cardStripes,
        displayTime: displayTime, tzOffsetMinutes: tzOffsetMinutes, clearAcceptedBy: clearAcceptedBy,
        clearClusterId: clearClusterId, clearDeduplicatedInto: clearDeduplicatedInto,
      );
}
