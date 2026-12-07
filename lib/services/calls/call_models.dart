import 'dart:math';

enum CallMediaMode { voice, video }

enum CallPhase { idle, ringingOut, ringingIn, connecting, active }

class EventVolunteerParticipant {
  final String userId;
  final String displayName;
  final String username;
  final String role;
  final String? avatarData;
  final String? avatarColor;
  final String? joinedAt;
  final String? bio;
  final String? profession;
  final String? interestText;
  final String? lastEventTitle;
  final String? lastEventCompletedAt;
  final String? linkedin;
  final String? instagram;
  final String? facebook;
  final bool isOnline;
  final double? latitude;
  final double? longitude;
  final String? locationPrecision;
  final int requestTicketCount;
  final int volunteeringDoneCount;
  final bool isMutedByMe, isCallBlockedByMe, isEventCallBlockedByMe, isBlockedByUser, isCallBlocked;

  const EventVolunteerParticipant({
    required this.userId,
    required this.displayName,
    this.username = '',
    this.role = 'volunteer',
    this.avatarData,
    this.avatarColor,
    this.joinedAt,
    this.bio,
    this.profession,
    this.interestText,
    this.lastEventTitle,
    this.lastEventCompletedAt,
    this.linkedin,
    this.instagram,
    this.facebook,
    this.isOnline = false,
    this.latitude,
    this.longitude,
    this.locationPrecision,
    this.requestTicketCount = 0,
    this.volunteeringDoneCount = 0,
    this.isMutedByMe = false,
    this.isCallBlockedByMe = false,
    this.isEventCallBlockedByMe = false,
    this.isBlockedByUser = false,
    this.isCallBlocked = false,
  });

  EventVolunteerParticipant copyWith({
    bool? isMutedByMe,
    bool? isCallBlockedByMe,
    bool? isEventCallBlockedByMe,
    bool? isBlockedByUser,
    bool? isCallBlocked,
  }) {
    final nextBlkMe = isCallBlockedByMe ?? this.isCallBlockedByMe;
    final nextEvBlkMe = isEventCallBlockedByMe ?? this.isEventCallBlockedByMe;
    final nextBlkBy = isBlockedByUser ?? this.isBlockedByUser;
    return EventVolunteerParticipant(
      userId: userId,
      displayName: displayName,
      username: username,
      role: role,
      avatarData: avatarData,
      avatarColor: avatarColor,
      joinedAt: joinedAt,
      bio: bio,
      profession: profession,
      interestText: interestText,
      lastEventTitle: lastEventTitle,
      lastEventCompletedAt: lastEventCompletedAt,
      linkedin: linkedin,
      instagram: instagram,
      facebook: facebook,
      isOnline: isOnline,
      latitude: latitude,
      longitude: longitude,
      locationPrecision: locationPrecision,
      requestTicketCount: requestTicketCount,
      volunteeringDoneCount: volunteeringDoneCount,
      isMutedByMe: isMutedByMe ?? this.isMutedByMe,
      isCallBlockedByMe: nextBlkMe,
      isEventCallBlockedByMe: nextEvBlkMe,
      isBlockedByUser: nextBlkBy,
      isCallBlocked: isCallBlocked ?? (nextBlkMe || nextEvBlkMe),
    );
  }

  factory EventVolunteerParticipant.fromJson(Map<String, dynamic> json) {
    final uid = (json['user_id'] ?? json['userId'] ?? '').toString().trim();
    final name = (json['display_name'] ?? json['displayName'] ?? json['username'] ?? 'Relawan').toString().trim();
    final blkMe = json['is_call_blocked_by_me'] == true;
    final evBlkMe = json['is_event_call_blocked_by_me'] == true;
    final blkBy = json['is_blocked_by_user'] == true || json['is_blocked_by_reporter'] == true;
    final lastEv = json['last_event'] is Map ? Map<String, dynamic>.from(json['last_event'] as Map) : null;
    return EventVolunteerParticipant(
      userId: uid,
      displayName: name.isEmpty ? 'Relawan' : name,
      username: (json['username'] ?? uid).toString().trim(),
      role: (json['role'] ?? 'volunteer').toString().trim(),
      avatarData: json['avatar_data']?.toString(),
      avatarColor: json['avatar_color']?.toString(),
      joinedAt: (json['joined_at'] ?? json['joinedAt'] ?? json['created_at'])?.toString(),
      bio: json['bio']?.toString(),
      profession: json['profession']?.toString(),
      interestText: (json['interest_text'] ?? json['interestText'])?.toString(),
      lastEventTitle: (lastEv?['title'] ?? json['last_event_title'])?.toString(),
      lastEventCompletedAt: (lastEv?['completed_at'] ?? json['last_event_completed_at'])?.toString(),
      linkedin: json['linkedin']?.toString(),
      instagram: json['instagram']?.toString(),
      facebook: json['facebook']?.toString(),
      isOnline: json['is_online'] == true || json['isOnline'] == true,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      locationPrecision: json['location_precision']?.toString(),
      requestTicketCount: (json['request_ticket_count'] as num?)?.toInt() ?? 0,
      volunteeringDoneCount: (json['volunteering_done_count'] as num?)?.toInt() ?? 0,
      isMutedByMe: json['is_muted_by_me'] == true,
      isCallBlockedByMe: blkMe,
      isEventCallBlockedByMe: evBlkMe,
      isBlockedByUser: blkBy,
      isCallBlocked: json['is_call_blocked'] == true || blkMe || evBlkMe,
    );
  }
}

class CallGroupMember {
  final String userId;
  final String displayName;
  final String? avatarData;
  final String? avatarColor;
  final String state;
  final bool isSelf;

  const CallGroupMember({
    required this.userId,
    required this.displayName,
    this.avatarData,
    this.avatarColor,
    this.state = 'active',
    this.isSelf = false,
  });

  bool get isRinging => state == 'ringing';
  bool get isBusy => state == 'busy';
  bool get isActive => state == 'active';

  factory CallGroupMember.fromJson(Map<String, dynamic> json, {String currentUserId = ''}) {
    final uid = (json['userId'] ?? json['user_id'] ?? '').toString().trim();
    final name = (json['displayName'] ?? json['display_name'] ?? 'Relawan').toString().trim();
    return CallGroupMember(
      userId: uid,
      displayName: name.isEmpty ? 'Relawan' : name,
      avatarData: (json['avatarData'] ?? json['avatar_data'])?.toString(),
      avatarColor: (json['avatarColor'] ?? json['avatar_color'])?.toString(),
      state: (json['state'] ?? 'active').toString().trim().toLowerCase(),
      isSelf: currentUserId.isNotEmpty && uid == currentUserId,
    );
  }
}

class CallSessionInfo {
  final String callId;
  final String eventId;
  final String peerUserId;
  final String peerName;
  final String? peerAvatarData;
  final String? peerAvatarColor;
  final String eventTitle;
  final CallMediaMode mediaMode;
  final bool isIncoming;
  final String? offerSdp;
  final bool isEventGroup;
  final String? groupSessionId;
  final String? roomName;
  final String? initiatorId;
  final List<CallGroupMember> groupMembers;
  final Map<String, dynamic>? pendingInviteLiveKit;

  const CallSessionInfo({
    required this.callId,
    required this.eventId,
    required this.peerUserId,
    required this.peerName,
    this.peerAvatarData,
    this.peerAvatarColor,
    this.eventTitle = 'Event Commensys',
    this.mediaMode = CallMediaMode.voice,
    this.isIncoming = false,
    this.offerSdp,
    this.isEventGroup = false,
    this.groupSessionId,
    this.roomName,
    this.initiatorId,
    this.groupMembers = const <CallGroupMember>[],
    this.pendingInviteLiveKit,
  });

  bool get isAdminCall => peerUserId.startsWith('usr_adm') || peerName.trim().toLowerCase() == 'commenmin';
  bool get isRealEventCall =>
      eventId.trim().isNotEmpty && eventId != 'SYSTEM-DIRECTORY' && eventId != 'SYSTEM-MODERATION';
  bool get canAddEventParticipants => !isAdminCall && isRealEventCall;
  String get effectiveSessionId => (groupSessionId != null && groupSessionId!.isNotEmpty) ? groupSessionId! : callId;

  CallSessionInfo copyWith({
    CallMediaMode? mediaMode,
    String? offerSdp,
    bool? isEventGroup,
    String? groupSessionId,
    String? roomName,
    String? initiatorId,
    List<CallGroupMember>? groupMembers,
    Map<String, dynamic>? pendingInviteLiveKit,
  }) => CallSessionInfo(
    callId: callId,
    eventId: eventId,
    peerUserId: peerUserId,
    peerName: peerName,
    peerAvatarData: peerAvatarData,
    peerAvatarColor: peerAvatarColor,
    eventTitle: eventTitle,
    mediaMode: mediaMode ?? this.mediaMode,
    isIncoming: isIncoming,
    offerSdp: offerSdp ?? this.offerSdp,
    isEventGroup: isEventGroup ?? this.isEventGroup,
    groupSessionId: groupSessionId ?? this.groupSessionId,
    roomName: roomName ?? this.roomName,
    initiatorId: initiatorId ?? this.initiatorId,
    groupMembers: groupMembers ?? this.groupMembers,
    pendingInviteLiveKit: pendingInviteLiveKit ?? this.pendingInviteLiveKit,
  );
}

String normalizeVolunteerDisplayName(String raw) {
  final clean = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (clean.isEmpty) return 'Relawan';
  final hasUpper = clean.contains(RegExp(r'[A-Z]'));
  final hasLower = clean.contains(RegExp(r'[a-z]'));
  if (!hasUpper || hasLower) return clean;
  return clean.split(' ').map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}').join(' ');
}

String formatVolunteerChipName(String raw) {
  final normalized = normalizeVolunteerDisplayName(raw);
  if (normalized.length <= 12) return normalized;
  final head = normalized.substring(0, 9).trimRight();
  return '$head...';
}

String generateCallToken([String prefix = 'c']) {
  final rnd = Random.secure();
  final a = rnd.nextInt(1 << 30).toRadixString(36);
  final b = rnd.nextInt(1 << 30).toRadixString(36);
  return '${prefix}_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}_$a$b';
}

String formatCallSafetyCode(String uidA, String uidB, String callId) {
  final pair = [uidA, uidB]..sort();
  final src = '${pair[0]}:${pair[1]}:$callId';
  var h = 2166136261;
  for (final code in src.codeUnits) {
    h ^= code;
    h = (h * 16777619) & 0x7fffffff;
  }
  return '${(h % 1000).toString().padLeft(3, '0')} ${((h ~/ 1000) % 1000).toString().padLeft(3, '0')}';
}
