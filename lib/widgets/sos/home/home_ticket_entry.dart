import '../../../models/assignment_offer.dart';
import '../../../models/incident.dart';
import '../account_modal/sos_account_stats.dart';

class HomeTicketEntry {
  final Incident incident;
  final AssignmentOffer? offer;

  const HomeTicketEntry({required this.incident, this.offer});

  String get reporterLabel {
    final name = incident.reporterName.trim();
    if (name.isEmpty) return 'Warga Siaga';
    return name;
  }

  String get caseTypeLabel {
    final urg = incident.urgency.trim().toUpperCase();
    final cat = incident.category.trim();
    if (urg.isEmpty) return cat.isEmpty ? 'Insiden' : cat;
    return cat.isEmpty ? urg : '$urg - $cat';
  }

  bool get isEmergencyTicket {
    final urg = incident.urgency.trim().toUpperCase();
    return urg.contains('P1') || urg == 'EMERGENCY' || urg == 'CRITICAL';
  }

  static const Map<String, String> _indonesianCategories = {
    'facility': 'Fasilitas',
    'fasilitas': 'Fasilitas',
    'infrastructure': 'Fasilitas',
    'medical': 'Medis',
    'medis': 'Medis',
    'fire': 'Kebakaran',
    'kebakaran': 'Kebakaran',
    'security': 'Keamanan',
    'keamanan': 'Keamanan',
    'traffic': 'Kecelakaan',
    'accident': 'Kecelakaan',
    'kecelakaan': 'Kecelakaan',
    'sos': 'Darurat',
    'emergency': 'Darurat',
    'darurat': 'Darurat',
    'other': 'Lainnya',
    'lainnya': 'Lainnya',
  };

  String get categoryOnlyLabel {
    final cat = incident.category.trim();
    if (cat.isEmpty) return 'Insiden';
    final mapped = _indonesianCategories[cat.toLowerCase()];
    if (mapped != null) return mapped;
    return '${cat[0].toUpperCase()}${cat.substring(1)}';
  }
}

List<HomeTicketEntry> mergeHomeTicketEntries(
  List<Incident> recentIncidents,
  List<AssignmentOffer> offers,
) {
  final offerById = <String, AssignmentOffer>{
    for (final offer in offers) offer.incidentId: offer,
  };
  final byId = <String, HomeTicketEntry>{};

  for (final offer in offers) {
    final inc = offer.incident;
    if (inc.status == 'cancelled' || (inc.deduplicatedInto != null && inc.deduplicatedInto!.isNotEmpty)) continue;
    byId[inc.id] = HomeTicketEntry(incident: inc, offer: offer);
  }
  for (final inc in recentIncidents) {
    if (inc.status == 'cancelled' || (inc.deduplicatedInto != null && inc.deduplicatedInto!.isNotEmpty)) continue;
    final prev = byId[inc.id];
    byId[inc.id] = HomeTicketEntry(incident: inc, offer: prev?.offer ?? offerById[inc.id]);
  }

  final entries = byId.values.toList();
  entries.sort((a, b) {
    final aTerm = a.incident.status == 'resolved' || a.incident.status == 'cancelled';
    final bTerm = b.incident.status == 'resolved' || b.incident.status == 'cancelled';
    if (aTerm != bTerm) return aTerm ? 1 : -1;
    return b.incident.createdAt.compareTo(a.incident.createdAt);
  });
  return entries;
}

String formatJoinedMonthLabel(String? rawIso) {
  if (rawIso == null || rawIso.trim().isEmpty) return 'Baru bergabung';
  final parsed = DateTime.tryParse(rawIso.trim());
  if (parsed == null) return 'Baru bergabung';
  final local = parsed.toLocal();
  return '${indonesianMonths[local.month - 1]} ${local.year}';
}

String formatTicketLocalTime(DateTime dt) {
  final local = dt.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
