import 'auth_session_codec.dart';

enum AuthEntryOrigin { none, login, register }

class AuthSession {
  final String userId;
  final String username;
  final String displayName;
  final String role;
  final String roleOrDefault;
  final String? phone;
  final String? email;
  final String bio;
  final String linkedin;
  final String instagram;
  final String facebook;
  final String? avatarData;
  final String? avatarColor;
  final String homeEpithet;
  final bool verified;
  final bool isDummy;
  final bool isProtected;
  final double? initialLat;
  final double? initialLng;
  final String profession;
  final String interestText;
  final bool surveyCompleted;
  final String? surveyCompletedAt;
  final Map<String, dynamic> surveyProfile;
  final bool surveyOfferOptIn;
  final bool shouldPromptSurvey;
  final String? createdAt;
  final String? updatedAt;
  final String accessToken;

  const AuthSession({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.role,
    required this.roleOrDefault,
    this.phone,
    this.email,
    this.bio = '',
    this.linkedin = '',
    this.instagram = '',
    this.facebook = '',
    this.avatarData,
    this.avatarColor,
    this.homeEpithet = '',
    required this.verified,
    this.isDummy = false,
    this.isProtected = false,
    this.initialLat,
    this.initialLng,
    this.profession = '',
    this.interestText = '',
    this.surveyCompleted = false,
    this.surveyCompletedAt,
    this.surveyProfile = const {},
    this.surveyOfferOptIn = true,
    this.shouldPromptSurvey = false,
    this.createdAt,
    this.updatedAt,
    required this.accessToken,
  });

  String get authorizationHeader => 'Bearer $accessToken';
  String get effectiveHomeEpithet =>
      homeEpithet.trim().isNotEmpty ? homeEpithet : resolveFallbackHomeEpithet(userId.isNotEmpty ? userId : username);

  AuthSession copyWithUserMap(Map<String, dynamic> user, {Map<String, dynamic>? survey}) =>
      mergeAuthSessionUserMap(this, user, survey: survey);

  Map<String, dynamic> toMap() => encodeAuthSessionToMap(this);

  factory AuthSession.fromApiPayload(Map<String, dynamic> payload) =>
      decodeAuthSessionFromApi(payload);
}
