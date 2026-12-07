/// Model anggota direktori komunitas/responden untuk panel `CommunityDirectoryPanel`.
class DirectoryMember {
  final String id;
  final String username;
  final String displayName;
  final String role;
  final String bio;
  final String instagram;
  final String profession;
  final String interestText;
  final List<String> detectedLabels;
  final bool surveyCompleted;
  final String? phone;
  final String? avatarData;
  final String? avatarColor;
  final bool isOnline;
  final bool isSelf;
  final double? latitude;
  final double? longitude;
  final double? accuracyM;
  final double? distanceM;

  const DirectoryMember({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    this.bio = '',
    this.instagram = '',
    this.profession = '',
    this.interestText = '',
    this.detectedLabels = const [],
    this.surveyCompleted = false,
    this.phone,
    this.avatarData,
    this.avatarColor,
    this.isOnline = false,
    this.isSelf = false,
    this.latitude,
    this.longitude,
    this.accuracyM,
    this.distanceM,
  });

  bool get hasCoordinates =>
      latitude != null &&
      longitude != null &&
      latitude!.isFinite &&
      longitude!.isFinite;

  factory DirectoryMember.fromMap(Map<String, dynamic> map) {
    final rawLabels = map['detected_labels'] ?? (map['survey_profile'] is Map ? (map['survey_profile'] as Map)['detected_labels'] : null);
    return DirectoryMember(
      id: '${map['id'] ?? map['user_id'] ?? ''}',
      username: '${map['username'] ?? 'user'}',
      displayName: '${map['display_name'] ?? map['username'] ?? 'Pengguna'}',
      role: '${map['role'] ?? 'reporter'}',
      bio: '${map['bio'] ?? ''}',
      instagram: '${map['instagram'] ?? ''}',
      profession: '${map['profession'] ?? ''}',
      interestText: '${map['interest_text'] ?? ''}',
      detectedLabels: rawLabels is List ? rawLabels.map((e) => '$e').toList() : const [],
      surveyCompleted: map['survey_completed'] == true,
      phone: map['phone'] as String?,
      avatarData: map['avatar_data'] as String?,
      avatarColor: map['avatar_color'] as String?,
      isOnline: map['is_online'] == true,
      isSelf: map['is_self'] == true,
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      accuracyM: (map['accuracy_m'] as num?)?.toDouble(),
      distanceM: (map['distance_m'] as num?)?.toDouble(),
    );
  }
}
