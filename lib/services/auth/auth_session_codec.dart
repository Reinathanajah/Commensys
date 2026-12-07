import 'auth_session_model.dart';

const List<String> _fallbackHomeEpithets = [
  'Sniveling Veteran', 'Raincoat Pathfinder', 'Nightshift Neighbor', 'Coffee-Fueled Scout',
  'Sidewalk Navigator', 'Crosswalk Watcher', 'Umbrella Tactician', 'Midnight Lamp Helper',
  'Cornerstone Local', 'Stormwatch Regular', 'Lantern Carrier', 'Calm Signal Runner',
];

String resolveFallbackHomeEpithet(String? seed) {
  final key = (seed ?? '').trim().toLowerCase();
  if (key.isEmpty) return _fallbackHomeEpithets.first;
  var acc = 2166136261;
  for (final code in key.codeUnits) {
    acc = ((acc ^ code) * 16777619) & 0x7FFFFFFF;
  }
  return _fallbackHomeEpithets[acc % _fallbackHomeEpithets.length];
}

double? parseSessionCoord(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('${value ?? ''}');

String _strOr(Map<String, dynamic> map, String key, String fallback) =>
    (map[key] as String?) ?? fallback;

bool _boolOr(Map<String, dynamic> map, String key, bool fallback) =>
    (map[key] as bool?) ?? fallback;

String _patchStr(Map<String, dynamic> map, String key, String fallback) =>
    map.containsKey(key) ? ((map[key] as String?) ?? '') : fallback;

String? _patchNullableStr(Map<String, dynamic> map, String key, String? fallback) =>
    map.containsKey(key) ? map[key] as String? : fallback;

String _resolveHomeEpithet(dynamic primary, dynamic secondary, String fallback) {
  final raw = (primary ?? secondary) as String?;
  return (raw != null && raw.trim().isNotEmpty) ? raw.trim() : fallback;
}

Map<String, dynamic> _asDynamicMap(dynamic raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

({
  String profession,
  String interestText,
  bool completed,
  String? completedAt,
  Map<String, dynamic> profile,
  bool offerOptIn,
  bool shouldPrompt,
}) _decodeApiSurveyFields(
  Map<String, dynamic> payload,
  Map<String, dynamic> user,
  Map<String, dynamic> survey,
) {
  final hasSurveyFlag = survey.containsKey('survey_completed') || user.containsKey('survey_completed');
  final rawDone = survey.containsKey('survey_completed') ? survey['survey_completed'] : user['survey_completed'];
  final profession = (survey['profession'] ?? user['profession'] ?? '') as String;
  final interestText = (survey['interest_text'] ?? user['interest_text'] ?? '') as String;
  final completed = rawDone == true && profession.trim().isNotEmpty && interestText.trim().isNotEmpty;
  final shouldPrompt = payload.containsKey('should_prompt_survey')
      ? payload['should_prompt_survey'] == true
      : (hasSurveyFlag && !completed);
  return (
    profession: profession,
    interestText: interestText,
    completed: completed,
    completedAt: (survey['survey_completed_at'] ?? user['survey_completed_at']) as String?,
    profile: _asDynamicMap(survey['survey_profile'] ?? user['survey_profile']),
    offerOptIn: (survey['offer_opt_in'] ?? user['survey_offer_opt_in']) != false,
    shouldPrompt: shouldPrompt,
  );
}

({
  String profession,
  String interestText,
  bool completed,
  String? completedAt,
  Map<String, dynamic> profile,
  bool offerOptIn,
  bool shouldPrompt,
}) _mergeSurveyPatch(
  AuthSession base,
  Map<String, dynamic> user,
  Map<String, dynamic> survey,
) {
  final hasFlag = survey.containsKey('survey_completed') || user.containsKey('survey_completed');
  final rawDone = survey.containsKey('survey_completed') ? survey['survey_completed'] : user['survey_completed'];
  final profession = _patchStr(survey, 'profession', _patchStr(user, 'profession', base.profession));
  final interest = _patchStr(survey, 'interest_text', _patchStr(user, 'interest_text', base.interestText));
  final completed = hasFlag
      ? (rawDone == true && profession.trim().isNotEmpty && interest.trim().isNotEmpty)
      : base.surveyCompleted;
  final rawProf = survey['survey_profile'] ?? user['survey_profile'];
  final offerOptIn = survey.containsKey('offer_opt_in')
      ? (survey['offer_opt_in'] != false)
      : (user.containsKey('survey_offer_opt_in') ? (user['survey_offer_opt_in'] != false) : base.surveyOfferOptIn);
  return (
    profession: profession,
    interestText: interest,
    completed: completed,
    completedAt: _patchNullableStr(survey, 'survey_completed_at', _patchNullableStr(user, 'survey_completed_at', base.surveyCompletedAt)),
    profile: rawProf is Map ? Map<String, dynamic>.from(rawProf) : base.surveyProfile,
    offerOptIn: offerOptIn,
    shouldPrompt: hasFlag ? !completed : base.shouldPromptSurvey,
  );
}

AuthSession mergeAuthSessionUserMap(
  AuthSession base,
  Map<String, dynamic> user, {
  Map<String, dynamic>? survey,
}) {
  final s = survey ?? const <String, dynamic>{};
  final nextRole = _strOr(user, 'role', base.role);
  final sv = _mergeSurveyPatch(base, user, s);
  return AuthSession(
    userId: _strOr(user, 'id', base.userId),
    username: _strOr(user, 'username', base.username),
    displayName: _strOr(user, 'display_name', base.displayName),
    role: nextRole,
    roleOrDefault: nextRole,
    phone: _patchNullableStr(user, 'phone', base.phone),
    email: _patchNullableStr(user, 'email', base.email),
    bio: _patchStr(user, 'bio', base.bio),
    linkedin: _patchStr(user, 'linkedin', base.linkedin),
    instagram: _patchStr(user, 'instagram', base.instagram),
    facebook: _patchStr(user, 'facebook', base.facebook),
    avatarData: _patchNullableStr(user, 'avatar_data', base.avatarData),
    avatarColor: _patchNullableStr(user, 'avatar_color', base.avatarColor),
    homeEpithet: _resolveHomeEpithet(s['home_epithet'], user['home_epithet'], base.effectiveHomeEpithet),
    verified: _boolOr(user, 'verified', base.verified),
    isDummy: _boolOr(user, 'is_dummy', base.isDummy),
    isProtected: _boolOr(user, 'protected', base.isProtected),
    initialLat: user.containsKey('initial_lat') ? parseSessionCoord(user['initial_lat']) : base.initialLat,
    initialLng: user.containsKey('initial_lng') ? parseSessionCoord(user['initial_lng']) : base.initialLng,
    profession: sv.profession,
    interestText: sv.interestText,
    surveyCompleted: sv.completed,
    surveyCompletedAt: sv.completedAt,
    surveyProfile: sv.profile,
    surveyOfferOptIn: sv.offerOptIn,
    shouldPromptSurvey: sv.shouldPrompt,
    createdAt: _patchNullableStr(user, 'created_at', base.createdAt),
    updatedAt: _patchNullableStr(user, 'updated_at', base.updatedAt),
    accessToken: base.accessToken,
  );
}

AuthSession decodeAuthSessionFromApi(Map<String, dynamic> payload) {
  final user = _asDynamicMap(payload['user']);
  final survey = _asDynamicMap(payload['survey']);
  final role = _strOr(user, 'role', 'reporter');
  final uid = _strOr(user, 'id', 'usr_unknown');
  final username = _strOr(user, 'username', 'pelapor');
  final sv = _decodeApiSurveyFields(payload, user, survey);
  return AuthSession(
    userId: uid,
    username: username,
    displayName: _strOr(user, 'display_name', _strOr(user, 'username', 'Pelapor')),
    role: role,
    roleOrDefault: role,
    phone: user['phone'] as String?,
    email: user['email'] as String?,
    bio: _strOr(user, 'bio', ''),
    linkedin: _strOr(user, 'linkedin', ''),
    instagram: _strOr(user, 'instagram', ''),
    facebook: _strOr(user, 'facebook', ''),
    avatarData: user['avatar_data'] as String?,
    avatarColor: (payload['avatar_color'] ?? user['avatar_color']) as String?,
    homeEpithet: _resolveHomeEpithet(payload['home_epithet'], user['home_epithet'], resolveFallbackHomeEpithet(uid)),
    verified: _boolOr(user, 'verified', true),
    isDummy: _boolOr(user, 'is_dummy', false),
    isProtected: _boolOr(user, 'protected', false),
    initialLat: parseSessionCoord(user['initial_lat']),
    initialLng: parseSessionCoord(user['initial_lng']),
    profession: sv.profession,
    interestText: sv.interestText,
    surveyCompleted: sv.completed,
    surveyCompletedAt: sv.completedAt,
    surveyProfile: sv.profile,
    surveyOfferOptIn: sv.offerOptIn,
    shouldPromptSurvey: sv.shouldPrompt,
    createdAt: user['created_at'] as String?,
    updatedAt: user['updated_at'] as String?,
    accessToken: _strOr(payload, 'access_token', ''),
  );
}

Map<String, dynamic> encodeAuthSessionToMap(AuthSession s) => {
  'user': {
    'id': s.userId,
    'username': s.username,
    'display_name': s.displayName,
    'role': s.role,
    'phone': s.phone,
    'email': s.email,
    'bio': s.bio,
    'linkedin': s.linkedin,
    'instagram': s.instagram,
    'facebook': s.facebook,
    'avatar_data': s.avatarData,
    'avatar_color': s.avatarColor,
    'home_epithet': s.effectiveHomeEpithet,
    'verified': s.verified,
    'is_dummy': s.isDummy,
    'protected': s.isProtected,
    'initial_lat': s.initialLat,
    'initial_lng': s.initialLng,
    'created_at': s.createdAt,
    'updated_at': s.updatedAt,
  },
  'survey': {
    'profession': s.profession,
    'interest_text': s.interestText,
    'survey_completed': s.surveyCompleted,
    'survey_completed_at': s.surveyCompletedAt,
    'survey_profile': s.surveyProfile,
    'offer_opt_in': s.surveyOfferOptIn,
  },
  'should_prompt_survey': s.shouldPromptSurvey,
  'access_token': s.accessToken,
};
