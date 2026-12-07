import 'assignment_offer_codec.dart';
import 'incident.dart';

class AssignmentOffer {
  final String id;
  final String incidentId;
  final String volunteerRef;
  final String offeredBy;
  final String status;
  final DateTime offeredAt;
  final DateTime? respondedAt;
  final String? responseNote;
  final Incident incident;
  final int? distanceM;
  final int? etaMinutes;
  final String? routeDescription;
  final List<List<double>>? routeGeometry;

  const AssignmentOffer({
    required this.id,
    required this.incidentId,
    required this.volunteerRef,
    this.offeredBy = 'system',
    this.status = 'pending',
    required this.offeredAt,
    this.respondedAt,
    this.responseNote,
    required this.incident,
    this.distanceM,
    this.etaMinutes,
    this.routeDescription,
    this.routeGeometry,
  });

  bool get isPending => status == 'pending' || status == 'offered' || status == 'broadcast';
  bool get isAccepted => status == 'accepted';
  bool isAcceptedBy(String? userId) =>
      isAccepted || (userId != null && userId.isNotEmpty && incident.acceptedVolunteers.contains(userId));
  bool get isRejected => status == 'rejected';
  bool get isCompleted => status == 'completed' || status == 'resolved';
  Map<String, dynamic>? get surveyMatch => incident.surveyMatch;

  AssignmentOffer copyWith({
    String? id,
    String? incidentId,
    String? volunteerRef,
    String? offeredBy,
    String? status,
    DateTime? offeredAt,
    DateTime? respondedAt,
    String? responseNote,
    Incident? incident,
    int? distanceM,
    int? etaMinutes,
    String? routeDescription,
    List<List<double>>? routeGeometry,
  }) {
    return AssignmentOffer(
      id: id ?? this.id,
      incidentId: incidentId ?? this.incidentId,
      volunteerRef: volunteerRef ?? this.volunteerRef,
      offeredBy: offeredBy ?? this.offeredBy,
      status: status ?? this.status,
      offeredAt: offeredAt ?? this.offeredAt,
      respondedAt: respondedAt ?? this.respondedAt,
      responseNote: responseNote ?? this.responseNote,
      incident: incident ?? this.incident,
      distanceM: distanceM ?? this.distanceM,
      etaMinutes: etaMinutes ?? this.etaMinutes,
      routeDescription: routeDescription ?? this.routeDescription,
      routeGeometry: routeGeometry ?? this.routeGeometry,
    );
  }

  Map<String, dynamic> toMap() => encodeAssignmentOffer(this);

  factory AssignmentOffer.fromMap(Map<String, dynamic> map) => decodeAssignmentOffer(map);
}
