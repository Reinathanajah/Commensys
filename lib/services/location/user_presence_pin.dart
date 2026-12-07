import 'package:latlong2/latlong.dart';

class UserPresencePin {
  final String userId;
  final String username;
  final String displayName;
  final String role;
  final LatLng point;
  final double? accuracyM;
  final String? locationSource;
  final String? updatedAt;
  final bool isOnline;
  final bool isSelf;
  final String locationPrecision;

  const UserPresencePin({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.role,
    required this.point,
    this.accuracyM,
    this.locationSource,
    this.updatedAt,
    required this.isOnline,
    required this.isSelf,
    required this.locationPrecision,
  });

  factory UserPresencePin.fromMap(Map<String, dynamic> map) {
    return UserPresencePin(
      userId: map['user_id'] as String? ?? 'unknown',
      username: map['username'] as String? ?? 'user',
      displayName:
          map['display_name'] as String? ?? (map['username'] as String? ?? 'User'),
      role: map['role'] as String? ?? 'reporter',
      point: LatLng(
        (map['latitude'] as num).toDouble(),
        (map['longitude'] as num).toDouble(),
      ),
      accuracyM: (map['accuracy_m'] as num?)?.toDouble(),
      locationSource: map['location_source'] as String?,
      updatedAt: map['updated_at'] as String?,
      isOnline: map['is_online'] as bool? ?? true,
      isSelf: map['is_self'] as bool? ?? false,
      locationPrecision: map['location_precision'] as String? ?? 'coarse',
    );
  }
}
