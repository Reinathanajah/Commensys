import '../../../../models/incident.dart';
import '../../../../services/api/api_http_exception.dart';
import '../../../../services/api_client.dart';
import '../../../../services/app_error_logger.dart';
import '../../../../services/auth_session_service.dart';
import '../../../../services/phone/phone_dialer_service.dart';
import '../../../../services/relations/user_relations_controller.dart';

class TicketReporterProfileData {
  final String identityKey, displayName;
  final String? userId, avatarData, avatarColor, joinedAt, phone;
  final String? bio, profession, interestText, lastEventTitle, lastEventCompletedAt;
  final String? linkedin, instagram, facebook;
  final int requestTicketCount, volunteeringDoneCount;
  final bool isLoading, isSelf, isMutedByMe, isCallBlockedByMe, isEventCallBlockedByMe, isBlockedByReporter;

  const TicketReporterProfileData({
    required this.identityKey,
    required this.displayName,
    this.userId,
    this.avatarData,
    this.avatarColor,
    this.joinedAt,
    this.phone,
    this.bio,
    this.profession,
    this.interestText,
    this.lastEventTitle,
    this.lastEventCompletedAt,
    this.linkedin,
    this.instagram,
    this.facebook,
    this.requestTicketCount = 0,
    this.volunteeringDoneCount = 0,
    this.isLoading = false,
    this.isSelf = false,
    this.isMutedByMe = false,
    this.isCallBlockedByMe = false,
    this.isEventCallBlockedByMe = false,
    this.isBlockedByReporter = false,
  });

  bool get isCallBlocked => isCallBlockedByMe || isEventCallBlockedByMe;

  String get interestSummary {
    final intr = (interestText ?? '').trim();
    final prof = (profession ?? '').trim();
    if (intr.isNotEmpty && prof.isNotEmpty && intr.toLowerCase() != prof.toLowerCase()) return '$prof, $intr';
    return intr.isNotEmpty ? intr : prof;
  }

  static T _pick<T>(T? next, T fallback) => next ?? fallback;

  TicketReporterProfileData copyWith({
    String? identityKey,
    String? displayName,
    String? userId,
    String? avatarData,
    String? avatarColor,
    String? joinedAt,
    String? phone,
    bool clearPhone = false,
    String? bio,
    String? profession,
    String? interestText,
    String? lastEventTitle,
    String? lastEventCompletedAt,
    String? linkedin,
    String? instagram,
    String? facebook,
    int? requestTicketCount,
    int? volunteeringDoneCount,
    bool? isLoading,
    bool? isSelf,
    bool? isMutedByMe,
    bool? isCallBlockedByMe,
    bool? isEventCallBlockedByMe,
    bool? isBlockedByReporter,
  }) => TicketReporterProfileData(
    identityKey: _pick(identityKey, this.identityKey),
    displayName: _pick(displayName, this.displayName),
    userId: _pick(userId, this.userId),
    avatarData: _pick(avatarData, this.avatarData),
    avatarColor: _pick(avatarColor, this.avatarColor),
    joinedAt: _pick(joinedAt, this.joinedAt),
    phone: clearPhone ? null : _pick(phone, this.phone),
    bio: _pick(bio, this.bio),
    profession: _pick(profession, this.profession),
    interestText: _pick(interestText, this.interestText),
    lastEventTitle: _pick(lastEventTitle, this.lastEventTitle),
    lastEventCompletedAt: _pick(lastEventCompletedAt, this.lastEventCompletedAt),
    linkedin: _pick(linkedin, this.linkedin),
    instagram: _pick(instagram, this.instagram),
    facebook: _pick(facebook, this.facebook),
    requestTicketCount: _pick(requestTicketCount, this.requestTicketCount),
    volunteeringDoneCount: _pick(volunteeringDoneCount, this.volunteeringDoneCount),
    isLoading: _pick(isLoading, this.isLoading),
    isSelf: _pick(isSelf, this.isSelf),
    isMutedByMe: _pick(isMutedByMe, this.isMutedByMe),
    isCallBlockedByMe: _pick(isCallBlockedByMe, this.isCallBlockedByMe),
    isEventCallBlockedByMe: _pick(isEventCallBlockedByMe, this.isEventCallBlockedByMe),
    isBlockedByReporter: _pick(isBlockedByReporter, this.isBlockedByReporter),
  );

  static String _nonEmptyStr(dynamic raw, String fallback) {
    final s = raw?.toString().trim() ?? '';
    return s.isNotEmpty ? s : fallback;
  }

  static String? _nonEmptyOptStr(dynamic raw, String? fallback) {
    final s = raw?.toString().trim() ?? '';
    return s.isNotEmpty ? s : fallback;
  }

  static bool _boolOr(Map<String, dynamic> raw, String key, bool fallback) => (raw[key] as bool?) ?? fallback;
  static int _intOr(Map<String, dynamic> raw, String key, int fallback) => (raw[key] as num?)?.toInt() ?? fallback;

  TicketReporterProfileData mergeFromBackend(Map<String, dynamic> raw) {
    final uidRaw = raw['user_id'] ?? raw['reporter_ref'];
    final blkMe = _boolOr(raw, 'is_call_blocked_by_me', isCallBlockedByMe);
    final evBlkMe = _boolOr(raw, 'is_event_call_blocked_by_me', isEventCallBlockedByMe);
    final serverPhone = (blkMe || evBlkMe) ? null : sanitizeDialablePhone(raw['reporter_phone']?.toString());
    final lastEv = raw['last_event'] is Map ? Map<String, dynamic>.from(raw['last_event'] as Map) : null;
    return copyWith(
      identityKey: _nonEmptyStr(uidRaw, identityKey),
      userId: _nonEmptyOptStr(uidRaw, userId),
      displayName: _nonEmptyStr(raw['display_name'], displayName),
      avatarData: (raw['avatar_data'] as String?) ?? avatarData,
      avatarColor: (raw['avatar_color'] as String?) ?? avatarColor,
      joinedAt: _nonEmptyOptStr(raw['joined_at'], joinedAt),
      phone: (blkMe || evBlkMe) ? null : (serverPhone ?? phone),
      clearPhone: blkMe || evBlkMe,
      bio: _nonEmptyOptStr(raw['bio'], bio),
      profession: _nonEmptyOptStr(raw['profession'], profession),
      interestText: _nonEmptyOptStr(raw['interest_text'], interestText),
      lastEventTitle: _nonEmptyOptStr(lastEv?['title'] ?? raw['last_event_title'], lastEventTitle),
      lastEventCompletedAt: _nonEmptyOptStr(lastEv?['completed_at'] ?? raw['last_event_completed_at'], lastEventCompletedAt),
      linkedin: _nonEmptyOptStr(raw['linkedin'], linkedin),
      instagram: _nonEmptyOptStr(raw['instagram'], instagram),
      facebook: _nonEmptyOptStr(raw['facebook'], facebook),
      isSelf: raw['is_self'] == true || isSelf,
      isMutedByMe: _boolOr(raw, 'is_muted_by_me', isMutedByMe),
      isCallBlockedByMe: blkMe,
      isEventCallBlockedByMe: evBlkMe,
      isBlockedByReporter: false,
      requestTicketCount: _intOr(raw, 'request_ticket_count', requestTicketCount),
      volunteeringDoneCount: _intOr(raw, 'volunteering_done_count', volunteeringDoneCount),
      isLoading: false,
    );
  }

  factory TicketReporterProfileData.fromEncounterJson(Map<String, dynamic> raw, {UserRelationsController? relations}) {
    final uid = (raw['user_id'] ?? '').toString().trim();
    final name = _nonEmptyStr(raw['display_name'] ?? raw['username'], 'Warga Siaga');
    final lastEv = raw['last_event'] is Map ? Map<String, dynamic>.from(raw['last_event'] as Map) : null;
    return TicketReporterProfileData(
      identityKey: uid.isNotEmpty ? uid : name,
      userId: uid.isEmpty ? null : uid,
      displayName: name,
      avatarData: raw['avatar_data']?.toString(),
      avatarColor: raw['avatar_color']?.toString(),
      joinedAt: raw['joined_at']?.toString(),
      bio: _nonEmptyOptStr(raw['bio'], null),
      profession: _nonEmptyOptStr(raw['profession'], null),
      interestText: _nonEmptyOptStr(raw['interest_text'], null),
      lastEventTitle: _nonEmptyOptStr(lastEv?['title'], null),
      lastEventCompletedAt: _nonEmptyOptStr(lastEv?['completed_at'], null),
      linkedin: _nonEmptyOptStr(raw['linkedin'], null),
      instagram: _nonEmptyOptStr(raw['instagram'], null),
      facebook: _nonEmptyOptStr(raw['facebook'], null),
      requestTicketCount: _intOr(raw, 'request_ticket_count', 0),
      volunteeringDoneCount: _intOr(raw, 'volunteering_done_count', 0),
      isMutedByMe: relations != null && uid.isNotEmpty ? relations.isMuted(uid) : raw['is_muted_by_me'] == true,
      isCallBlockedByMe: relations != null && uid.isNotEmpty ? relations.isCallBlockedByMe(uid) : raw['is_call_blocked_by_me'] == true,
    );
  }
}

bool _isReporterSessionSelf(String ref, String displayName, AuthSession? session) {
  if (session == null) return false;
  if (ref.isNotEmpty) return ref == session.userId || ref == session.username;
  return displayName.toLowerCase() == session.displayName.trim().toLowerCase();
}

({int reqCount, int volDoneCount}) _countReporterActivity(List<Incident> allIncidents, Set<String> refs) {
  if (allIncidents.isEmpty || refs.isEmpty) return (reqCount: 1, volDoneCount: 0);
  var reqCount = 0, volDoneCount = 0;
  for (final item in allIncidents) {
    if (refs.contains(item.reporterRef?.trim())) reqCount++;
    final isVol = refs.contains(item.acceptedBy?.trim()) || item.acceptedVolunteers.any(refs.contains);
    if (isVol && item.status.toLowerCase() == 'resolved') volDoneCount++;
  }
  return (reqCount: reqCount, volDoneCount: volDoneCount);
}

({bool muted, bool blkMe, bool evBlkMe}) _initialRelationFlags({
  required bool isSelf,
  required String? targetKey,
  required String eventId,
  UserRelationsController? relations,
}) {
  if (isSelf || relations == null) return (muted: false, blkMe: false, evBlkMe: false);
  return (
    muted: relations.isMuted(targetKey),
    blkMe: relations.isCallBlockedByMe(targetKey),
    evBlkMe: relations.isEventCallBlockedByMe(targetKey, eventId),
  );
}

String? _initialReporterPhone({
  required Incident incident,
  required bool isSelf,
  required bool blocked,
  AuthSession? session,
}) {
  if (blocked) return null;
  final direct = sanitizeDialablePhone(incident.reporterPhone);
  if (direct != null) return direct;
  return isSelf ? sanitizeDialablePhone(session?.phone) : null;
}

TicketReporterProfileData buildInitialReporterProfile({
  required Incident incident,
  AuthSession? session,
  List<Incident> allIncidents = const <Incident>[],
  String? avatarData,
  String? avatarColor,
  UserRelationsController? relations,
  bool isLoading = false,
}) {
  final ref = (incident.reporterRef ?? '').trim();
  final rawName = incident.reporterName.trim();
  final displayName = rawName.isNotEmpty ? rawName : 'Warga Siaga';
  final isSelf = _isReporterSessionSelf(ref, displayName, session);
  final selfSession = isSelf ? session : null;
  final refs = <String>{if (ref.isNotEmpty) ref, if (selfSession != null && selfSession.userId.isNotEmpty) selfSession.userId};
  final counts = _countReporterActivity(allIncidents, refs);
  final targetKey = ref.isNotEmpty ? ref : null;
  final rel = _initialRelationFlags(isSelf: isSelf, targetKey: targetKey, eventId: incident.id, relations: relations);
  final phone = _initialReporterPhone(incident: incident, isSelf: isSelf, blocked: rel.blkMe || rel.evBlkMe, session: session);
  return TicketReporterProfileData(
    identityKey: ref.isNotEmpty ? ref : displayName,
    userId: targetKey,
    displayName: displayName,
    avatarData: avatarData ?? selfSession?.avatarData,
    avatarColor: avatarColor ?? selfSession?.avatarColor,
    joinedAt: selfSession?.createdAt,
    phone: phone,
    bio: selfSession?.bio,
    profession: selfSession?.profession,
    interestText: selfSession?.interestText,
    lastEventTitle: incident.title,
    lastEventCompletedAt: incident.createdAt.toUtc().toIso8601String(),
    linkedin: selfSession?.linkedin,
    instagram: selfSession?.instagram,
    facebook: selfSession?.facebook,
    requestTicketCount: counts.reqCount,
    volunteeringDoneCount: counts.volDoneCount,
    isLoading: isLoading,
    isSelf: isSelf,
    isMutedByMe: rel.muted,
    isCallBlockedByMe: rel.blkMe,
    isEventCallBlockedByMe: rel.evBlkMe,
  );
}

TicketReporterProfileData applyRelationSnapshot(TicketReporterProfileData current, UserRelationsController rel, {String? eventId}) {
  final uid = current.userId ?? current.identityKey;
  if (current.isSelf || uid.isEmpty) return current;
  final blkMe = rel.isCallBlockedByMe(uid);
  final evBlkMe = eventId != null && eventId.isNotEmpty ? rel.isEventCallBlockedByMe(uid, eventId) : current.isEventCallBlockedByMe;
  return current.copyWith(isMutedByMe: rel.isMuted(uid), isCallBlockedByMe: blkMe, isEventCallBlockedByMe: evBlkMe, clearPhone: blkMe || evBlkMe);
}

Future<bool> executeReporterRelationToggle({
  required String targetId, required bool isMute, required bool next,
  UserRelationsController? relations, ApiClient? api, required String authHeader,
}) async {
  if (relations != null) return isMute ? relations.setMute(targetId, next) : relations.setBlockCall(targetId, next);
  if (api == null || authHeader.isEmpty) return false;
  try {
    if (isMute) { await api.setUserEventMute(targetUserId: targetId, mute: next, authorizationHeader: authHeader); }
    else { await api.setUserCallBlock(targetUserId: targetId, block: next, authorizationHeader: authHeader); }
    return true;
  } on ApiHttpException catch (err) {
    recordHandledError('ReporterRelation', err); return false;
  } on Exception catch (err) {
    recordHandledError('ReporterRelation', err); return false;
  }
}

Future<bool> executeEventCallBlockToggle({
  required String eventId, required String targetId, required bool next,
  UserRelationsController? relations, ApiClient? api, required String authHeader,
}) async {
  if (relations != null) return relations.setEventCallBlock(eventId, targetId, next);
  if (api == null || authHeader.isEmpty || eventId.trim().isEmpty) return false;
  try {
    await api.setEventCallBlock(eventId: eventId, targetUserId: targetId, block: next, authorizationHeader: authHeader);
    return true;
  } on ApiHttpException catch (err) {
    recordHandledError('EventCallBlock', err); return false;
  } on Exception catch (err) {
    recordHandledError('EventCallBlock', err); return false;
  }
}
